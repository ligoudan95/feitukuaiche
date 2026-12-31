import csv
import json
import math
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CONFIG = ROOT / 'config_demo'


def document(name):
    return json.loads((CONFIG / f'{name}.json').read_text(encoding='utf-8-sig'))


def table(name):
    with (CONFIG / f'{name}.csv').open(encoding='utf-8-sig', newline='') as stream:
        return {row['id']: row for row in csv.DictReader(stream)}


def test_economy_price_spreads_and_no_batch_arbitrage():
    offers = document('station_offers')
    resources = table('resources')
    recipes = document('recipes')['recipes']
    for resource, purchase in offers['resources'].items():
        assert purchase > int(resources[resource]['base_sell_price'])
    for definition in offers['equipment'].values():
        assert definition['buy'] > definition['sell']
    recycle = document('specialties')['recycle']
    for recipe_id, recipe in recipes.items():
        for batch in range(1, document('train_rules')['max_batch'] + 1):
            cost = sum(offers['resources'][resource] * count * batch for resource, count in recipe['input'].items())
            sale = sum(int(resources[resource]['base_sell_price']) * count * batch for resource, count in recipe['output'].items())
            if recipe_id == recycle['recipe']:
                sale += (batch // recycle['batch']) * recycle['amount'] * int(resources[recycle['refund']]['base_sell_price'])
            assert cost > sale, (recipe_id, batch)


def test_economy_round_trip_ledger_and_payback():
    offers = document('station_offers')
    resources = table('resources')
    modules = table('train_modules')
    fuel = 12 * offers['fuel_price']
    ordinary = 4 * int(resources['scrap']['base_sell_price']) + 8 * int(resources['mechanical_part']['base_sell_price']) - fuel - 12 * offers['resources']['ammo']
    crafted = 8 * int(resources['mechanical_part']['base_sell_price']) - fuel - 4 * offers['resources']['ammo']
    bench = modules['ammo_bench']
    capital = int(bench['install_cost_credit']) + int(bench['install_cost_scrap']) * int(resources['scrap']['base_sell_price']) + int(bench['install_cost_parts']) * int(resources['mechanical_part']['base_sell_price'])
    assert ordinary == 12 and crafted == 20
    assert capital == 67 and math.ceil(capital / (crafted - ordinary)) == 9


def test_routes_own_fuel_and_new_mass_baseline():
    routes = document('routes')['routes']
    assert {key: route['base_fuel_cost'] for key, route in routes.items()} == {
        'ash_to_old_yard': 4, 'old_yard_to_ash': 4, 'old_yard_to_red_relay': 7,
    }
    assert all('base_fuel_cost' not in row for row in table('maps').values())
    state = document('initial_state')['state']
    cars, modules, resources = table('train_car_types'), table('train_modules'), table('resources')
    mass = document('train_rules')['locomotive_weight']
    for car in state['train']['cars']:
        mass += float(cars[car['car_type_id']]['base_weight'])
        mass += sum(float(modules[module]['weight']) for module in car['installed_modules'])
    mass += sum(float(resources[resource]['unit_weight']) * count for resource, count in state['inventory'].items() if resources[resource]['category'] != 'quest')
    equipment = table('equipment')
    mass += float(equipment[table('protagonists')[state['protagonist_id']]['starting_weapon_id']]['mass_grams']) / 1000
    mass += sum(float(equipment[row['starting_weapon_id']]['mass_grams']) / 1000 for row in table('companions').values())
    assert math.isclose(mass, 103.9)
    settings = document('routes')['settings']
    assert math.ceil(routes['ash_to_old_yard']['base_fuel_cost'] * (1 + mass / settings['weight_reference'] * settings['weight_fuel_rate'])) == 6


def test_economy_ui_has_no_direct_reward_or_inventory_write():
    text = (ROOT / 'scripts/economy_panels.gd').read_text(encoding='utf-8-sig')
    for forbidden in ('inventory[', 'inventory.add(', 'claim_reward(', 'train.cars.append(', 'save_state('):
        assert forbidden not in text
