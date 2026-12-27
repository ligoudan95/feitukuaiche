"""Project-local image client for the configured GPT and Banana model families."""
from __future__ import annotations

import argparse
import base64
import json
from pathlib import Path
import re
import sys
import time
import urllib.error
import urllib.request

ROOT = Path(__file__).resolve().parents[1]


def request_json(url, key, payload=None, timeout=300):
    data = None if payload is None else json.dumps(payload, ensure_ascii=False).encode("utf-8")
    headers = {"Authorization": "Bearer " + key, "Content-Type": "application/json"}
    request = urllib.request.Request(url, data=data, headers=headers)
    try:
        with urllib.request.urlopen(request, timeout=timeout) as response:
            return json.load(response)
    except urllib.error.HTTPError as error:
        body = error.read().decode("utf-8", "replace")
        body = re.sub(r"sk-[A-Za-z0-9_-]+", "[REDACTED]", body)
        raise RuntimeError(f"HTTP {error.code}: {body[:2000]}") from None


def save_private(name, data):
    directory = ROOT / "output/imagegen/private"
    directory.mkdir(parents=True, exist_ok=True)
    (directory / name).write_text(json.dumps(data, ensure_ascii=False, indent=2), encoding="utf-8")


def quota_exhausted(value):
    text = json.dumps(value, ensure_ascii=False).lower()
    return any(term in text for term in (
        "insufficient_quota", "quota exhausted", "quota exceeded",
        "insufficient balance", "余额不足", "额度不足", "额度耗尽",
    ))


def make_payload(route, model, prompt):
    request_type = route["request_type"]
    if request_type == "grsai_generate":
        return {
            "model": model,
            "prompt": prompt,
            "aspectRatio": "16:9",
            "imageSize": "2K",
            "webHook": "-1",
        }
    if request_type == "chat_completions":
        return {
            "model": model,
            "messages": [{"role": "user", "content": prompt + "\nOutput one 16:9 landscape image, 2K."}],
        }
    if request_type == "images_generations":
        return {
            "model": model,
            "prompt": prompt,
            "size": "1536x1024",
            "response_format": "b64_json",
        }
    raise RuntimeError("Unsupported image request type: " + str(request_type))


def route_url(route):
    request_type = route["request_type"]
    if request_type == "grsai_generate":
        return route["generate_url"]
    if request_type == "chat_completions":
        return route["base_url"] + "/chat/completions"
    if request_type == "images_generations":
        return route["base_url"] + "/images/generations"
    raise RuntimeError("Unsupported image request type: " + str(request_type))


def generate(config, keys, prompt, model_family="banana"):
    providers = config["providers"]
    primary = providers["primary"]
    fallback = providers["fallback"]
    if model_family not in primary["model_families"] or model_family not in fallback["model_families"]:
        raise RuntimeError("Unsupported model family: " + model_family)

    primary_route = primary["model_families"][model_family]
    fallback_route = fallback["model_families"][model_family]
    try:
        result = request_json(
            route_url(primary_route),
            keys[primary["credential_index"]],
            make_payload(primary_route, primary_route["model"], prompt),
        )
    except RuntimeError as error:
        if not quota_exhausted(str(error)):
            raise
        result = {"error": str(error)}

    if quota_exhausted(result):
        print("一次性站点额度耗尽，切换到 Ken 站点并保持模型族 " + model_family, flush=True)
        result = request_json(
            route_url(fallback_route),
            keys[fallback["credential_index"]],
            make_payload(fallback_route, fallback_route["model"], prompt),
        )
        return result, fallback, fallback_route, False
    return result, primary, primary_route, primary_route["request_type"] == "grsai_generate"


def find_images(value):
    found = []
    if isinstance(value, dict):
        for key, item in value.items():
            if key in ("url", "image_url", "imageUrl", "b64_json") and isinstance(item, str):
                if item.startswith(("https://", "http://", "data:image/")) or key == "b64_json":
                    found.append((key, item))
            elif key != "prompt":
                found.extend(find_images(item))
    elif isinstance(value, list):
        for item in value:
            found.extend(find_images(item))
    elif isinstance(value, str):
        pattern = r"!\[[^\]]*\]\((https?://[^\s)]+|data:image/[^\s)]+)\)"
        for url in re.findall(pattern, value):
            found.append(("url", url))
    return list(dict.fromkeys(found))


def poll_grsai(result, route, key, output_stem):
    images = find_images(result)
    nested = result.get("data") if isinstance(result, dict) else None
    task = result.get("id") or (nested.get("id") if isinstance(nested, dict) else None)
    if images or not task or result.get("status") in ("failed", "error"):
        return result, images
    print("Task created. Resume ID " + str(task), flush=True)
    for _ in range(80):
        time.sleep(10)
        result = request_json(route["result_url"], key, {"id": task})
        save_private(output_stem + "-response.json", result)
        images = find_images(result)
        print("Task status " + str(result.get("status", result.get("code", "unknown"))), flush=True)
        if images or result.get("status") in ("failed", "error"):
            break
    return result, images


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--prompt-file", required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--model-family", choices=("banana", "gpt"), default="banana")
    parser.add_argument("--resume", help="Resume a primary-site task without creating another paid request")
    args = parser.parse_args()

    config = json.loads((ROOT / "config/imagegen.json").read_text(encoding="utf-8"))
    source = ROOT / config["credential_document"]
    keys = re.findall(r"sk-[A-Za-z0-9_-]+", source.read_text(encoding="utf-8-sig"))
    out = (ROOT / args.out).resolve()
    if not out.is_relative_to(ROOT):
        raise RuntimeError("Output must be within this project")
    if out.exists():
        raise RuntimeError("Output already exists. Choose a versioned filename.")

    prompt = (ROOT / args.prompt_file).read_text(encoding="utf-8").strip()
    primary = config["providers"]["primary"]
    primary_route = primary["model_families"][args.model_family]
    if args.resume:
        result = request_json(primary_route["result_url"], keys[primary["credential_index"]], {"id": args.resume})
        provider = primary
        route = primary_route
        async_result = True
    else:
        result, provider, route, async_result = generate(config, keys, prompt, args.model_family)

    save_private(out.stem + "-response.json", result)
    if async_result:
        result, images = poll_grsai(result, route, keys[provider["credential_index"]], out.stem)
        save_private(out.stem + "-response.json", result)
    else:
        images = find_images(result)
    if not images:
        raise RuntimeError("No image returned. Response saved privately. Do not recreate the task blindly.")

    _, value = images[0]
    if value.startswith(("https://", "http://")):
        with urllib.request.urlopen(value, timeout=120) as response:
            image = response.read()
    else:
        image = base64.b64decode(value.split(",", 1)[-1])
    if not image.startswith((bytes.fromhex("89504e47"), bytes.fromhex("ffd8"), b"RIFF")):
        raise RuntimeError("Response was not a recognized image")

    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_bytes(image)
    metadata = {
        "model_family": args.model_family,
        "model": route["model"],
        "provider": provider["name"],
        "prompt_file": args.prompt_file,
        "requested_aspect_ratio": "16:9",
        "requested_size": "2K",
    }
    out.with_suffix(".json").write_text(json.dumps(metadata, ensure_ascii=False, indent=2), encoding="utf-8")
    print("Saved " + str(out), flush=True)


if __name__ == "__main__":
    try:
        main()
    except Exception as error:
        print(str(error), file=sys.stderr)
        sys.exit(1)
