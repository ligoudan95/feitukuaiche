import csv
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CONFIG = ROOT / "config_demo"

def read_csv(name):
    with (CONFIG / name).open(encoding="utf-8-sig", newline="") as stream:
        return list(csv.DictReader(stream))

def read_json(name):
    return json.loads((CONFIG / name).read_text(encoding="utf-8-sig"))

def test_m1_config_files_are_parseable():
    for name in ["resources.csv", "train_car_types.csv", "train_modules.csv"]:
        assert read_csv(name)
    assert read_json("initial_state.json")["version"] == 2

def test_m6_control_bindings_and_hints():
    config = read_json("input_actions.json")
    assert config["version"] == 3
    actions = config["actions"]
    assert actions["pause"] == ["ESCAPE", "JOY_BUTTON_START"]
    assert actions["command_modifier"] == ["JOY_AXIS_TRIGGER_LEFT"]
    assert actions["fire"][1] == "JOY_AXIS_TRIGGER_RIGHT"
    assert 0 <= config["defaults"]["deadzone"] <= config["limits"]["max_deadzone"] < 100
    tokens = [token for pair in actions.values() for token in pair]
    assert len(set(tokens)) == len(tokens)
    orders = config["commands"]
    assert {pair[1] for pair in orders.values()} == {f"JOY_BUTTON_{name}" for name in "ABXY"}
    assert all(pair[0] not in tokens for pair in orders.values())
    labels = read_json("feedback.json")["text"]
    assert "{interact}" in labels["search"] and "{interact}" in labels["enter"]
    assert "{extract}" in labels["extract"]
    assert all("{" + key + "}" in labels["controls"] for key in ("move", "aim", "fire", "interact", "extract"))

def test_m6_display_and_dialogue():
    inputs = read_json("input_actions.json")
    limits = inputs["limits"]
    assert limits["min_scale"] == 90 and limits["max_scale"] == 130
    assert limits["confirm_seconds"] == 15
    assert limits["min_subtitle"] <= inputs["defaults"]["subtitle_size"] <= limits["max_subtitle"]
    feedback = read_json("feedback.json")
    assert feedback["version"] == 2
    actors = {row["id"] for row in read_csv("companions.csv")} | {feedback["protagonist"]["id"]}
    assert set(feedback["dialogue"]) == {"workshop_visit", "yard_route", "bench_installed"}
    for record in feedback["dialogue"].values():
        assert record["speaker"] in actors and record["line"].strip()

def test_m1_ids_are_unique_and_initial_state_references_exist():
    resources = read_csv("resources.csv")
    cars = read_csv("train_car_types.csv")
    modules = read_csv("train_modules.csv")
    assert len({row["id"] for row in resources}) == len(resources)
    assert len({row["id"] for row in cars}) == len(cars)
    assert len({row["id"] for row in modules}) == len(modules)
    resource_ids = {row["id"] for row in resources}
    car_ids = {row["id"] for row in cars}
    module_ids = {row["id"] for row in modules}
    state = read_json("initial_state.json")["state"]
    assert set(state["inventory"]).issubset(resource_ids)
    assert all(car["car_type_id"] in car_ids for car in state["train"]["cars"])
    assert all(module_id in module_ids for car in state["train"]["cars"] for module_id in car["installed_modules"])
    assert set(state["unlocked_modules"]).issubset(module_ids)

def test_m1_costs_and_car_compatibility_are_complete():
    cars = read_csv("train_car_types.csv")
    modules = read_csv("train_modules.csv")
    resource_ids = {row["id"] for row in read_csv("resources.csv")}
    assert all(row["allowed_slot_types"] for row in cars)
    for module in modules:
        for field in ["install_cost_credit", "install_cost_scrap", "install_cost_parts"]:
            assert int(module[field]) >= 0
        assert module["slot_type"]
    assert {"credit", "scrap", "mechanical_part"}.issubset(resource_ids)

def test_m1_install_and_remove_rule_without_engine_dependency():
    modules = {row["id"]: row for row in read_csv("train_modules.csv")}
    inventory = {"credit": 300, "scrap": 18, "mechanical_part": 6}
    module = modules["disassembly_bench"]
    cost = {"credit": int(module["install_cost_credit"]), "scrap": int(module["install_cost_scrap"]), "mechanical_part": int(module["install_cost_parts"])}
    assert all(inventory[key] >= value for key, value in cost.items())
    for key, value in cost.items():
        inventory[key] -= value
    assert inventory == {"credit": 260, "scrap": 13, "mechanical_part": 3}
    refund = {key: int(value * 0.5) for key, value in cost.items()}
    for key, value in refund.items():
        inventory[key] += value
    assert inventory == {"credit": 280, "scrap": 15, "mechanical_part": 4}


def test_m4_route_and_rewards_are_reachable():
    initial = read_json("initial_state.json")["state"]
    quests = read_json("quests.json")["quests"]
    departure = quests["quest_departure"]
    relay = next(row for row in read_csv("maps.csv") if row["id"] == "red_relay")
    module = relay["required_module_id"]
    assert relay["unlock_quest_id"] == "quest_departure"
    assert module == "disassembly_bench" and module not in initial["unlocked_modules"]
    assert {"type": "unlock_module", "target_id": module} in departure["rewards"]
    assert "quest_red_relay" in departure["unlocks"]
    assert relay["id"] not in initial["unlocked_nodes"]
    yard = read_json("explorations.json")["maps"]["old_yard"]
    boxes = {box["id"]: box for box in yard["containers"]}
    locked = boxes[yard["objective_container_id"]]
    options = read_json("events.json")["events"]["broken_rail"]["options"]
    for option in options:
        inventory = initial["inventory"].copy()
        for cost in option["costs"]:
            inventory[cost["resource_id"]] -= cost["amount"]
        for box in [locked, boxes["shelf_crate"]]:
            for key, value in box["rewards"].items():
                inventory[key] += value
        for goal in departure["objectives"]:
            if goal["type"] == "obtain_resource":
                assert inventory[goal["target_id"]] >= goal["amount"]


def test_config_reject_duplicate_json_ids():
    def unique(pairs):
        result = dict(pairs)
        assert len(result) == len(pairs), f"Duplicate key in {path.name}: {[key for key, _ in pairs]}"
        return result

    for path in CONFIG.glob("*.json"):
        json.loads(path.read_text(encoding="utf-8-sig"), object_pairs_hook=unique)


def test_m5_feedback_configuration():
    exploration = read_json("explorations.json")
    assert exploration["version"] == 6
    assert all(exploration["settings"][key] > 0 for key in ("interaction_radius", "pixels_per_meter", "movement_scale", "projectile_speed_mps", "enemy_radius_px", "projectile_radius_px"))
    for enemy in read_csv("enemies.csv"):
        assert 0 < float(enemy["warning_seconds"]) <= float(enemy["attack_interval_seconds"])
    labels = read_json("feedback.json")["text"]
    assert all(text.strip() for text in labels.values())
    for key, values in {"hit": (12,), "kill": ("劫掠者",), "vitals": (75, 12), "car": (95, 1, 3), "search": ("箱",), "return": (12.5,), "loot": ("废料",), "found": ("图纸",)}.items():
        assert labels[key] % values
