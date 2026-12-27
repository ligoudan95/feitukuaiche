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
    assert read_json("initial_state.json")["version"] == 1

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
