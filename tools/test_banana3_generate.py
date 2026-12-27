import unittest
from unittest.mock import patch

import banana3_generate as client


class ClientTests(unittest.TestCase):
    def config(self):
        return {
            "providers": {
                "primary": {
                    "name": "一次性站点",
                    "credential_index": 1,
                    "model_families": {
                        "banana": {
                            "model": "nano-banana-3",
                            "request_type": "grsai_generate",
                            "generate_url": "https://primary.test/generate",
                            "result_url": "https://primary.test/result",
                        },
                        "gpt": {
                            "model": "gpt-image-2.6",
                            "request_type": "grsai_generate",
                            "generate_url": "https://primary.test/generate",
                            "result_url": "https://primary.test/result",
                        },
                    },
                },
                "fallback": {
                    "name": "ken站点",
                    "credential_index": 0,
                    "model_families": {
                        "banana": {
                            "model": "gemini-3-pro-image",
                            "request_type": "chat_completions",
                            "base_url": "https://fallback.test/v1",
                        },
                        "gpt": {
                            "model": "gpt-image-2.6",
                            "request_type": "images_generations",
                            "base_url": "https://fallback.test/v1",
                        },
                    },
                },
            }
        }

    def test_quota_detection(self):
        self.assertTrue(client.quota_exhausted({"error": "insufficient_quota"}))
        self.assertTrue(client.quota_exhausted({"error": "余额不足"}))
        self.assertFalse(client.quota_exhausted({"error": "rate limit exceeded"}))
        self.assertFalse(client.quota_exhausted({"error": "model not register"}))

    def test_payloads(self):
        banana = {
            "model": "nano-banana-3",
            "request_type": "grsai_generate",
            "generate_url": "https://x",
            "result_url": "https://x",
        }
        gpt = {
            "model": "gpt-image-2.6",
            "request_type": "images_generations",
            "base_url": "https://x",
        }
        self.assertEqual(client.make_payload(banana, banana["model"], "prompt")["model"], "nano-banana-3")
        self.assertEqual(client.make_payload(gpt, gpt["model"], "prompt")["size"], "1536x1024")

    def test_extract_images(self):
        self.assertEqual(client.find_images({"data": [{"url": "https://example.com/a.png"}]}), [("url", "https://example.com/a.png")])
        self.assertEqual(client.find_images({"choices": [{"message": {"content": "![image](https://example.com/a.png)"}}]}), [("url", "https://example.com/a.png")])
        self.assertEqual(client.find_images({"data": [{"b64_json": "YWJj"}]}), [("b64_json", "YWJj")])

    @patch.object(client, "request_json")
    def test_primary_banana(self, request):
        request.return_value = {"data": [{"url": "https://example.com/a.png"}]}
        result, provider, route, async_result = client.generate(self.config(), ["first", "second"], "prompt", "banana")
        self.assertEqual(route["model"], "nano-banana-3")
        self.assertTrue(async_result)
        self.assertEqual(request.call_count, 1)

    @patch.object(client, "request_json")
    def test_primary_gpt(self, request):
        request.return_value = {"data": [{"url": "https://example.com/a.png"}]}
        result, provider, route, async_result = client.generate(self.config(), ["first", "second"], "prompt", "gpt")
        self.assertEqual(route["model"], "gpt-image-2.6")
        self.assertTrue(async_result)
        self.assertEqual(request.call_args.args[0], "https://primary.test/generate")

    @patch.object(client, "request_json")
    def test_banana_quota_fallback(self, request):
        request.side_effect = [RuntimeError("insufficient_quota"), {"choices": [{"message": {"content": "![image](https://example.com/a.png)"}}]}]
        result, provider, route, async_result = client.generate(self.config(), ["first", "second"], "prompt", "banana")
        self.assertEqual(route["model"], "gemini-3-pro-image")
        self.assertFalse(async_result)
        self.assertEqual(request.call_args.args[0], "https://fallback.test/v1/chat/completions")

    @patch.object(client, "request_json")
    def test_gpt_quota_fallback(self, request):
        request.side_effect = [RuntimeError("insufficient_quota"), {"data": [{"b64_json": "YWJj"}]}]
        result, provider, route, async_result = client.generate(self.config(), ["first", "second"], "prompt", "gpt")
        self.assertEqual(route["model"], "gpt-image-2.6")
        self.assertFalse(async_result)
        self.assertEqual(request.call_args.args[0], "https://fallback.test/v1/images/generations")

    @patch.object(client, "request_json")
    def test_no_fallback_for_connection_error(self, request):
        request.side_effect = RuntimeError("connection failed")
        with self.assertRaises(RuntimeError):
            client.generate(self.config(), ["first", "second"], "prompt", "gpt")
        self.assertEqual(request.call_count, 1)


if __name__ == "__main__":
    unittest.main()
