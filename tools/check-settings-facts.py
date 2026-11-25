"""Check v1 facts against runtime references and published schema surfaces."""

import json
import re
from pathlib import Path

root = Path(__file__).resolve().parent.parent
facts_text = (root / "src/settings_facts.zig").read_text()
pattern = re.compile(
    r'pub const (\w+) = Setting\{\s*\.name = "([^"]+)",\s*'
    r'\.kind = "([^"]+)",\s*\.default_json = "([^"]+)",\s*'
    r'\.sources = "([^"]+)",\s*\.env = "([^"]*)"\s*\};'
)
facts = {symbol: {"name": name, "type": kind, "default": default,
                  "sources": sources.split(","), "env": env}
         for symbol, name, kind, default, sources, env in pattern.findall(facts_text)}
assert set(facts) == {"limit", "exclude", "modules", "schema"}
default_match = re.search(r"pub const default_limit: usize = (\d+);", facts_text)
assert default_match and default_match.group(1) == facts["limit"]["default"]
common = json.loads((root / "schemas/common.schema.json").read_text())["$defs"]
assert set(common) == {fact["name"] for fact in facts.values()} | {
    "literal-prefix", "module-name", "module-directory"
}
assert common["exclude-prefix"]["items"] == {"$ref": "#/$defs/literal-prefix"}
assert common["modules"]["propertyNames"] == {"$ref": "#/$defs/module-name"}
assert common["modules"]["additionalProperties"]["items"] == {"$ref": "#/$defs/module-directory"}
help_text = (root / "src/cli.zig").read_text().split("pub const CliMode", 1)[0]
manual = (root / "man/git-hotspots.1").read_text()
runtime = (root / "src/settings.zig").read_text()
for symbol, fact in facts.items():
    definition = common[fact["name"]]
    assert definition["type"] == fact["type"]
    assert definition["x-sources"] == fact["sources"]
    if fact["default"] == "absent":
        assert "default" not in definition
    else:
        assert definition["default"] == json.loads(fact["default"])
    assert fact["name"] in help_text and fact["name"] in manual
    assert f"facts.{symbol}.name" in runtime
    if fact["env"]:
        assert fact["env"] in help_text and fact["env"] in manual
        assert f"env.get(facts.{symbol}.env)" in runtime
for source in ("user", "project"):
    schema = json.loads((root / f"schemas/{source}.schema.json").read_text())
    assert schema["additionalProperties"] is False
    expected = {f["name"] for f in facts.values() if source in f["sources"]}
    assert set(schema["properties"]) == expected
    for name, entry in schema["properties"].items():
        assert entry == {"$ref": f"common.schema.json#/$defs/{name}"}
assert common["limit"]["minimum"] == 1
maximum = re.search(r"pub const schema_limit_max: u64 = (\d+);", facts_text)
assert maximum and common["limit"]["maximum"] == int(maximum.group(1))
assert f'limit: positive integer, default {facts["limit"]["default"]}' in help_text
assert f'limit (positive integer, default {facts["limit"]["default"]})' in manual
assert 'exclude-prefix: array of literal prefixes, default []' in help_text
assert 'modules: project only; $schema: inert string metadata in either file' in help_text
assert 'modules (project only)' in manual and 'default []' in manual
cli = (root / "src/cli.zig").read_text()
assert '"--" ++ facts.limit.name' in cli and '"--" ++ facts.exclude.name' in cli
model = (root / "src/model.zig").read_text()
assert "limit: usize = settings_facts.default_limit" in model
print("settings facts: runtime identifiers, defaults, schemas, help and manual checked")
