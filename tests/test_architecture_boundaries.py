from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
CORE = ROOT / "scripts/core"


def source(name):
    return (CORE / name).read_text(encoding="utf-8-sig")


def test_runtime_dependencies_are_session_only():
    for name in ("ammunition_runtime", "targeting_runtime", "skill_runtime", "rescue_runtime", "follower_runtime", "action_runtime"):
        text = source(name + ".gd")
        for forbidden in ("App.", "save_service.gd", "crew_model.gd", "data_registry.gd", "state.inventory", "state.quests"):
            assert forbidden not in text, (name, forbidden)
        assert "battle_context.gd" in text


def test_ui_has_no_domain_write_path():
    text = (ROOT / "scripts/exploration.gd").read_text(encoding="utf-8-sig")
    for forbidden in ("squad.cancel(", "squad.ability(", "squad.reload_gun(", "squad.switch_actor(", "battle.enter(", "battle.presented(", "App.exploration_service.selected_id="):
        assert forbidden not in text
    assert 'exploration_read_model.gd' in text
    assert 'squad_read_model.gd' in text
    assert not re.search(r"(?:squad|battle)\.[a-z_]+\s*=(?!=)", text)


def test_file_transport_does_not_import_gameplay():
    text = source("save_service.gd")
    for forbidden in ("crew_model.gd", "squad.gd", "exploration_service.gd", "old_yard", "shelf_crate"):
        assert forbidden not in text
    codec = source("save_codec.gd")
    assert "old_yard" not in codec
    assert "shelf_crate" not in source("crew_model.gd")


def test_runtime_module_dependency_graph_is_acyclic():
    graph = {}
    for path in CORE.glob("*.gd"):
        text = path.read_text(encoding="utf-8-sig")
        graph[path.name] = re.findall(r'preload\("res://scripts/core/([^"/]+\.gd)"\)', text)
    assert sum(map(len, graph.values())) > 30, "dependency scan matched no real edges"
    visiting, visited = set(), set()

    def visit(node):
        assert node not in visiting, f"cyclic script dependency at {node}"
        if node in visited:
            return
        visiting.add(node)
        for child in graph.get(node, ()):
            visit(child)
        visiting.remove(node)
        visited.add(node)

    for node in graph:
        visit(node)


def test_mod_loader_never_loads_executable_content():
    text = source("content_pack_loader.gd")
    for forbidden in ("ResourceLoader", "load(", "load_resource_pack", "OS.execute", "GDScript", "Expression.new"):
        assert forbidden not in text
    assert all(name in text for name in ('"resources"', '"weapons"', '"equipment"'))
