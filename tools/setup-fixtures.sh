#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
FIX="$ROOT/fixtures"
mkdir -p "$FIX"

setup_repo() {
  repo=$1
  git init -q -b main "$repo"
  git -C "$repo" config user.name "Fixture Author"
  git -C "$repo" config user.email "fixture@example.invalid"
  git -C "$repo" config commit.gpgsign false
}

commit_all() {
  repo=$1
  date=$2
  msg=$3
  git -C "$repo" add -A
  GIT_AUTHOR_DATE="$date" GIT_COMMITTER_DATE="$date" git -C "$repo" commit -q -m "$msg"
}

make_basic() {
  repo="$FIX/basic"
  rm -rf "$repo"
  mkdir -p "$repo/src" "$repo/docs"
  setup_repo "$repo"

  printf 'Git Hotspots Fixture\n' > "$repo/README.md"
  printf 'one\n' > "$repo/src/app.txt"
  commit_all "$repo" '2026-01-01T00:00:00+0000' 'initial files'

  printf 'one\ntwo\nthree\n' > "$repo/src/app.txt"
  printf 'alpha\n' > "$repo/src/lib.txt"
  commit_all "$repo" '2026-01-02T00:00:00+0000' 'expand app and lib'

  printf 'one\ntwo\nthree\nfour\n' > "$repo/src/app.txt"
  printf 'guide\nnotes\n' > "$repo/docs/guide.md"
  commit_all "$repo" '2026-01-03T00:00:00+0000' 'add guide and app line'

  printf 'alpha\nbeta\ngamma\n' > "$repo/src/lib.txt"
  commit_all "$repo" '2026-01-04T00:00:00+0000' 'expand lib'
}

make_edge() {
  repo="$FIX/edge"
  rm -rf "$repo"
  mkdir -p "$repo/weird" "$repo/bin" "$repo/mass" "$repo/tie" "$repo/glob"
  setup_repo "$repo"

  printf 'one\n' > "$repo/tie/a.txt"
  printf 'one\n' > "$repo/tie/b.txt"
  printf 'space\n' > "$repo/weird/path with space.txt"
  printf 'unicode\n' > "$repo/weird/éclair.txt"
  printf 'tab\n' > "$repo/weird/tab	name.txt"
  printf 'glob literal\n' > "$repo/glob/[literal]*.txt"
  printf 'old\n' > "$repo/old-name.txt"
  printf 'gone\n' > "$repo/gone.txt"
  printf '\000\001\002\003' > "$repo/bin/blob.bin"
  commit_all "$repo" '2026-02-01T00:00:00+0000' 'initial edge files'

  printf 'one\ntwo\n' > "$repo/tie/a.txt"
  printf 'one\ntwo\n' > "$repo/tie/b.txt"
  commit_all "$repo" '2026-02-02T00:00:00+0000' 'equal tie changes'

  git -C "$repo" mv old-name.txt renamed.txt
  rm "$repo/gone.txt"
  printf '\000\004\005\006' >> "$repo/bin/blob.bin"
  commit_all "$repo" '2026-02-03T00:00:00+0000' 'rename delete binary'

  i=1
  while [ "$i" -le 55 ]; do
    printf 'generated %s\n' "$i" > "$repo/mass/file-$i.txt"
    i=$((i + 1))
  done
  commit_all "$repo" '2026-02-04T00:00:00+0000' 'large generated import'

  git -C "$repo" checkout -q -b side HEAD~1
  printf 'side\n' > "$repo/side.txt"
  commit_all "$repo" '2026-02-05T00:00:00+0000' 'side branch change'
  git -C "$repo" checkout -q main
  GIT_AUTHOR_DATE='2026-02-06T00:00:00+0000' GIT_COMMITTER_DATE='2026-02-06T00:00:00+0000' git -C "$repo" merge -q --no-ff side -m 'merge side branch'
}

make_scope() {
  repo="$FIX/scope"
  rm -rf "$repo"
  mkdir -p "$repo/src" "$repo/.flow" "$repo/.zig-cache" "$repo/zig-out" "$repo/target" "$repo/node_modules/pkg" "$repo/dist" "$repo/build" "$repo/coverage" "$repo/vendor" "$repo/glob" "$repo/weird" "$repo/docs"
  setup_repo "$repo"

  printf 'pub fn main() void {}\n' > "$repo/src/app.txt"
  printf 'old name\n' > "$repo/src/old.zig"
  printf 'adapter one\n' > "$repo/src/vendor_adapter.zig"
  printf 'helper one\n' > "$repo/src/buildtool.zig"
  printf 'adapter one\n' > "$repo/src/vendoradapter.zig"
  printf 'included to excluded one\n' > "$repo/src/to-cache.txt"
  printf 'chain cross one\n' > "$repo/src/chain-start.txt"
  printf 'coverage docs one\n' > "$repo/docs/coverage.md"
  printf 'vendor one\n' > "$repo/vendor/lib.txt"
  printf 'literal glob\n' > "$repo/glob/[literal]*.txt"
  printf 'tab scoped\n' > "$repo/weird/tab	name.txt"
  printf 'state one\n' > "$repo/.flow/state.yaml"
  printf 'cache one\n' > "$repo/.zig-cache/file.txt"
  printf 'zig-out one\n' > "$repo/zig-out/app.bin"
  printf 'target one\n' > "$repo/target/app.o"
  printf 'module one\n' > "$repo/node_modules/pkg/index.js"
  printf 'dist one\n' > "$repo/dist/app.js"
  printf 'build one\n' > "$repo/build/app.o"
  printf 'coverage one\n' > "$repo/coverage/report.txt"
  commit_all "$repo" '2026-03-01T00:00:00+0000' 'initial source and workflow files'

  git -C "$repo" mv src/old.zig src/new.zig
  printf 'pub fn main() void {\n  // v2\n}\n' > "$repo/src/app.txt"
  printf 'state one\nstate two\n' > "$repo/.flow/state.yaml"
  printf 'cache one\ncache two\n' > "$repo/.zig-cache/file.txt"
  printf 'zig-out one\nzig-out two\n' > "$repo/zig-out/app.bin"
  printf 'target one\ntarget two\n' > "$repo/target/app.o"
  printf 'excluded to excluded one\n' > "$repo/target/excluded-chain-a.txt"
  printf 'module one\nmodule two\n' > "$repo/node_modules/pkg/index.js"
  printf 'dist one\ndist two\n' > "$repo/dist/app.js"
  printf 'build one\nbuild two\n' > "$repo/build/app.o"
  printf 'coverage one\ncoverage two\n' > "$repo/coverage/report.txt"
  commit_all "$repo" '2026-03-02T00:00:00+0000' 'change app and workflow state'

  printf 'state one\nstate two\nstate three\n' > "$repo/.flow/state.yaml"
  printf 'other workflow\n' > "$repo/.flow/other.yaml"
  printf 'cache one\ncache two\ncache three\n' > "$repo/.zig-cache/file.txt"
  printf 'module one\nmodule two\nmodule three\n' > "$repo/node_modules/pkg/index.js"
  git -C "$repo" mv src/to-cache.txt .zig-cache/from-src.txt
  git -C "$repo" mv target/excluded-chain-a.txt build/excluded-chain-b.txt
  git -C "$repo" mv src/chain-start.txt node_modules/pkg/chain-mid.txt
  commit_all "$repo" '2026-03-03T00:00:00+0000' 'workflow-only churn'

  printf 'vendor one\nvendor two\n' > "$repo/vendor/lib.txt"
  printf 'adapter one\nadapter two\n' > "$repo/src/vendor_adapter.zig"
  printf 'helper one\nhelper two\n' > "$repo/src/buildtool.zig"
  printf 'adapter one\nadapter two\n' > "$repo/src/vendoradapter.zig"
  printf 'coverage docs one\ncoverage docs two\n' > "$repo/docs/coverage.md"
  git -C "$repo" mv node_modules/pkg/chain-mid.txt src/chain-final.txt
  commit_all "$repo" '2026-03-04T00:00:00+0000' 'vendor and adapter change'

  printf 'pub fn main() void {\n  // v2\n  // v3\n}\n' > "$repo/src/app.txt"
  printf 'state one\nstate two\nstate three\nstate four\n' > "$repo/.flow/state.yaml"
  printf 'adapter one\nadapter two\nadapter three\n' > "$repo/src/vendor_adapter.zig"
  printf 'module one\nmodule two\nmodule three\nmodule four\n' > "$repo/node_modules/pkg/index.js"
  commit_all "$repo" '2026-03-05T00:00:00+0000' 'mixed source and workflow churn'
}

make_lineage() {
  repo="$FIX/lineage"
  rm -rf "$repo"
  mkdir -p "$repo/src" "$repo/vendor" "$repo/braced" "$repo/chain" "$repo/cochange"
  setup_repo "$repo"

  printf 'simple one\n' > "$repo/simple-old.txt"
  printf 'braced one\n' > "$repo/braced/old-name.txt"
  printf 'chain one\n' > "$repo/chain/a.txt"
  printf 'edit one\n' > "$repo/rename-edit-old.txt"
  printf 'deleted one\n' > "$repo/deleted-old.txt"
  printf 'cross one\n' > "$repo/vendor/cross-old.txt"
  printf 'co one\n' > "$repo/cochange/old.txt"
  printf 'peer one\n' > "$repo/cochange/peer.txt"
  commit_all "$repo" '2026-04-01T00:00:00+0000' 'initial lineage files'

  printf 'co one\nco two\n' > "$repo/cochange/old.txt"
  printf 'peer one\npeer two\n' > "$repo/cochange/peer.txt"
  commit_all "$repo" '2026-04-02T00:00:00+0000' 'cochange before rename'

  git -C "$repo" mv simple-old.txt simple-new.txt
  git -C "$repo" mv braced/old-name.txt braced/new-name.txt
  git -C "$repo" mv chain/a.txt chain/b.txt
  git -C "$repo" mv rename-edit-old.txt rename-edit-new.txt
  printf 'edit one\nedit two\n' > "$repo/rename-edit-new.txt"
  git -C "$repo" mv deleted-old.txt deleted-new.txt
  git -C "$repo" mv vendor/cross-old.txt src/cross-new.txt
  git -C "$repo" mv cochange/old.txt cochange/new.txt
  printf 'co one\nco two\nco three\n' > "$repo/cochange/new.txt"
  printf 'peer one\npeer two\npeer three\n' > "$repo/cochange/peer.txt"
  commit_all "$repo" '2026-04-03T00:00:00+0000' 'rename files with edits'

  git -C "$repo" mv chain/b.txt chain/c.txt
  printf 'chain one\nchain two\n' > "$repo/chain/c.txt"
  rm "$repo/deleted-new.txt"
  printf 'co one\nco two\nco three\nco four\n' > "$repo/cochange/new.txt"
  printf 'peer one\npeer two\npeer three\npeer four\n' > "$repo/cochange/peer.txt"
  commit_all "$repo" '2026-04-04T00:00:00+0000' 'chained rename delete and cochange after rename'
}


make_symbols() {
  repo="$FIX/symbols"
  rm -rf "$repo"
  mkdir -p "$repo/src"
  setup_repo "$repo"

  cat > "$repo/src/example.zig" <<'EOF'
const banner = 1;



pub fn zebra() void {}



const spacer = 2;



fn alpha() void {}
EOF
  printf 'not zig\n' > "$repo/src/readme.txt"
  cat > "$repo/src/target.zig" <<'EOF'
pub fn target() void {}
EOF
  ln -s target.zig "$repo/src/link.zig"
  commit_all "$repo" '2026-05-01T00:00:00+0000' 'initial symbol files'

  cat > "$repo/src/example.zig" <<'EOF'
const banner = 10;



pub fn zebra() void {
    return;
}



const spacer = 20;



fn alpha() void {}
EOF
  commit_all "$repo" '2026-05-02T00:00:00+0000' 'expand zig function'

  cat > "$repo/src/broken.zig" <<'EOF'
pub fn broken() void {
EOF
  commit_all "$repo" '2026-05-02T00:00:00+0000' 'add invalid zig fixture'
}

make_zig_relationships() {
  repo="$FIX/zig-relationships"
  rm -rf "$repo"
  mkdir -p "$repo/src"
  setup_repo "$repo"

  cat > "$repo/src/relations.zig" <<'EOF'
const std = @import("std");
const helper = @import("helper.zig");

pub fn main() void {
    helper.run();
    localHelper();
    unresolvedCall();
    _ = helper.value;
    _ = unknown_name;
    _ = @TypeOf(localHelper);
}

fn localHelper() void {}
EOF
  cat > "$repo/src/helper.zig" <<'EOF'
pub const value = 1;
pub fn run() void {}
EOF
  commit_all "$repo" '2026-05-03T00:00:00+0000' 'initial zig relationship fixture'
}

make_go_symbols() {
  repo="$FIX/go-symbols"
  rm -rf "$repo"
  mkdir -p "$repo/src"
  setup_repo "$repo"

  cat > "$repo/src/old-example.go" <<'EOF'
package symbols

import "example.com/worker"

const (
    Alpha = 1
    Beta = 2
)

var Gamma = 3

func Zebra() {}

type Service struct{}
type Runner interface{ Run() }

func (s Service) Method() {
    Zebra()
    Gamma = Alpha
    missingValue
    s.Field
    worker.Name
}
EOF
  printf '' > "$repo/src/empty.go"
  cat > "$repo/src/broken.go" <<'EOF'
package symbols
func {
EOF
  cat > "$repo/src/caveated.go" <<'EOF'
// Code generated by local fixture; DO NOT EDIT.
//go:build linux
package symbols

import "C"

func Visible() {}
EOF
  cat > "$repo/src/other.go" <<'EOF'
package symbols

func OtherOnly() {}
EOF
  cat > "$repo/src/target.go" <<'EOF'
package symbols

func Target() {}
EOF
  ln -s target.go "$repo/src/link.go"
  python3 - <<'PY' > "$repo/src/large.go"
print('package symbols')
print('func Large() {}')
print('// ' + 'x' * (1024 * 1024 + 1))
PY
  cat > "$repo/src/missing.go" <<'EOF'
package symbols

func Missing() {}
EOF
  commit_all "$repo" '2026-05-01T00:00:00+0000' 'initial go symbol files'

  git -C "$repo" mv src/old-example.go src/example.go
  cat > "$repo/src/example.go" <<'EOF'
package symbols

import "example.com/worker"

const (
    Alpha = 1
    Beta = 2
)

var Gamma = 3

func Zebra() {
    return
}

type Service struct{}
type Runner interface{ Run() }

func (s Service) Method() {
    Zebra()
    Gamma = Alpha
    missingValue
    s.Field
    worker.Name
}
EOF
  rm "$repo/src/missing.go"
  commit_all "$repo" '2026-05-02T00:00:00+0000' 'expand go symbol functions'
}

make_python_symbols() {
  repo="$FIX/python-symbols"
  rm -rf "$repo"
  mkdir -p "$repo/src"
  setup_repo "$repo"

  cat > "$repo/src/old_example.py" <<'EOF'
"""Module fixture with Markdown-sensitive text: ```python and | tables |."""

from __future__ import annotations

CONSTANT = 1
mutable_value = 2
FIRST, SECOND = (1, 2)
locals()["DYNAMIC"] = 3

@decorator
def top_function(arg):
    local_value = 1

    def inner_function():
        return arg

    class InnerClass:
        pass

    return inner_function

@decorator
class Outer:
    class Nested:
        pass

    @decorator
    def method(self):
        def method_inner():
            return self
        return method_inner

def café():
    return "unicode"
EOF
  printf '' > "$repo/src/empty.py"
  cat > "$repo/src/invalid_partial.py" <<'EOF'
def broken(:
    pass
EOF
  cat > "$repo/src/generated.py" <<'EOF'
# Code generated by local fixture; DO NOT EDIT.
AUTO_CONSTANT = 1

def generated_function():
    return AUTO_CONSTANT
EOF
  cat > "$repo/src/other.py" <<'EOF'
def OtherOnly():
    return 1
EOF
  cat > "$repo/src/markdown|path.py" <<'EOF'
def pipe_path():
    return "|"
EOF
  cat > "$repo/src/target.py" <<'EOF'
def target():
    return 1
EOF
  ln -s target.py "$repo/src/link.py"
  python3 - <<'PY' > "$repo/src/large.py"
print('def Large():')
print('    return 1')
print('# ' + 'x' * (1024 * 1024 + 1))
PY
  cat > "$repo/src/missing.py" <<'EOF'
def missing():
    return 1
EOF
  commit_all "$repo" '2026-05-01T00:00:00+0000' 'initial python symbol files'

  git -C "$repo" mv src/old_example.py src/example.py
  cat > "$repo/src/example.py" <<'EOF'
"""Module fixture with Markdown-sensitive text: ```python and | tables |."""

from __future__ import annotations

CONSTANT = 1
mutable_value = 2
FIRST, SECOND = (1, 2)
locals()["DYNAMIC"] = 3

@decorator
def top_function(arg):
    local_value = 1

    def inner_function():
        return arg

    class InnerClass:
        pass

    return inner_function

@decorator
class Outer:
    class Nested:
        pass

    @decorator
    def method(self):
        def method_inner():
            return self
        return method_inner

def café():
    return "unicode"
EOF
  rm "$repo/src/missing.py"
  commit_all "$repo" '2026-05-02T00:00:00+0000' 'expand python symbol functions'
}

make_javascript_symbols() {
  repo="$FIX/javascript-symbols"
  rm -rf "$repo"
  mkdir -p "$repo/src"
  setup_repo "$repo"

  cat > "$repo/src/old-example.mjs" <<'EOF'
// Supported JavaScript query subset fixture.
export const EXPORTED_CONSTANT = 1;
let mutableValue = 2;
var legacyValue = 3;

export function topFunction(input) {
  function innerFunction() {
    return input;
  }
  return innerFunction();
}

class LocalClass {
  methodOne() {
    function methodInner() {
      return 1;
    }
    return methodInner();
  }
}

export class ExportedClass {
  render() {
    return "<tag>[safe](link)";
  }
}

function café() {
  return "unicode";
}

const ignoredObject = { field: 1 };
({ dynamicName: mutableValue });
EOF
  cat > "$repo/src/commonjs.cjs" <<'EOF'
// CommonJS export fixture.
const localOnly = 1;
exports.makeThing = function makeThing() {
  return localOnly;
};
module.exports.Widget = class Widget {
  run() {
    return "ok";
  }
};
exports.ANSWER = 42;
EOF
  cat > "$repo/src/component.jsx" <<'EOF'
export function View() {
  return <main id="proof">ok</main>;
}

const element = <View />;
EOF
  cat > "$repo/src/anonymous_exports.js" <<'EOF'
export default function () {
  return 1;
}

module.exports = function () {
  return 2;
};
EOF
  printf '/* Code generated; DO NOT EDIT. */const GENERATED_VALUE=1;function generatedFunction(){return GENERATED_VALUE;}\n' > "$repo/src/generated.min.js"
  printf 'export function broken(\n' > "$repo/src/invalid_partial.js"
  printf '' > "$repo/src/empty.js"
  cat > "$repo/src/other.js" <<'EOF'
export function OtherOnly() {
  return 1;
}
EOF
  cat > "$repo/src/target.js" <<'EOF'
export function target() {
  return 1;
}
EOF
  ln -s target.js "$repo/src/link.js"
  python3 - <<'PY' > "$repo/src/large.js"
print('export function Large() {')
print('  return 1;')
print('}')
print('// ' + 'x' * (1024 * 1024 + 1))
PY
  cat > "$repo/src/missing.js" <<'EOF'
export function missing() {
  return 1;
}
EOF
  commit_all "$repo" '2026-05-01T00:00:00+0000' 'initial javascript symbol files'

  git -C "$repo" mv src/old-example.mjs src/example.mjs
  cat > "$repo/src/example.mjs" <<'EOF'
// Supported JavaScript query subset fixture.
export const EXPORTED_CONSTANT = 1;
let mutableValue = 2;
var legacyValue = 3;

export function topFunction(input) {
  function innerFunction() {
    return input;
  }
  return innerFunction();
}

class LocalClass {
  methodOne() {
    function methodInner() {
      return 1;
    }
    return methodInner();
  }
}

export class ExportedClass {
  render() {
    return "<tag>[safe](link)";
  }
}

function café() {
  return "unicode";
}

const ignoredObject = { field: 1 };
({ dynamicName: mutableValue });
EOF
  rm "$repo/src/missing.js"
  commit_all "$repo" '2026-05-02T00:00:00+0000' 'expand javascript symbol functions'
}

make_lua_symbols() {
  repo="$FIX/lua-symbols"
  rm -rf "$repo"
  mkdir -p "$repo/src"
  setup_repo "$repo"

  cat > "$repo/src/old-example.lua" <<'EOF'
-- Module comment: table-like words are not exposed.
local CONFIG = "markdown | value"
local mutable_value = 2
local exports = {
  answer = 42,
  build = function(input)
    local ignored_inner = input
    return ignored_inner
  end,
  Nested = {
    skipped = function()
      return "not module-level"
    end,
  },
}

local function local_worker()
  local inside = function()
    return "inside"
  end
  return inside()
end

function exports.make_thing()
  return exports.answer
end

function exports:run()
  return local_worker()
end

return exports
EOF
  printf '' > "$repo/src/empty.lua"
  cat > "$repo/src/invalid_partial.lua" <<'EOF'
local function broken(
  return 1
EOF
  cat > "$repo/src/generated.lua" <<'EOF'
-- Code generated by fixture; DO NOT EDIT.
local AUTO_VALUE = 1
local generated = {
  make = function()
    return AUTO_VALUE
  end,
}
EOF
  cat > "$repo/src/dynamic_table_assignment.lua" <<'EOF'
local exports = {}
local dynamic_name = "run"
exports[dynamic_name] = function()
  return true
end
exports.static = function()
  return false
end
return exports
EOF
  cat > "$repo/src/metatable_heavy.lua" <<'EOF'
local Thing = {}
local mt = {
  __index = function(_, key)
    return Thing[key]
  end,
  __call = function()
    return "called"
  end,
}
setmetatable(Thing, mt)

function Thing:new()
  return setmetatable({}, mt)
end

return Thing
EOF
  cat > "$repo/src/embedded_dsl.lua" <<'EOF'
-- embedded DSL fixture
local query = [[
SELECT function_not_lua FROM widgets
WHERE name = "function fake()"
]]

local template = [[
{% function also_not_lua() %}
]]

return query .. template
EOF
  cat > "$repo/src/other.lua" <<'EOF'
local function other_only()
  return 1
end

return other_only
EOF
  cat > "$repo/src/target.lua" <<'EOF'
local function target()
  return 1
end

return target
EOF
  ln -s target.lua "$repo/src/link.lua"
  python3 - <<'PY' > "$repo/src/large.lua"
print('local function Large()')
print('  return 1')
print('end')
print('-- ' + 'x' * (1024 * 1024 + 1))
PY
  cat > "$repo/src/missing.lua" <<'EOF'
local function missing()
  return 1
end

return missing
EOF
  commit_all "$repo" '2026-05-01T00:00:00+0000' 'initial lua symbol files'

  git -C "$repo" mv src/old-example.lua src/example.lua
  rm "$repo/src/missing.lua"
  commit_all "$repo" '2026-05-02T00:00:00+0000' 'expand lua symbol functions'
}

make_typescript_symbols() {
  repo="$FIX/typescript-symbols"
  rm -rf "$repo"
  mkdir -p "$repo/src"
  setup_repo "$repo"

  cat > "$repo/src/old-example.ts" <<'EOF'
// Supported TypeScript query subset fixture.
export const EXPORTED_FLAG = true;
let mutableCount = 1;

export function compute(input: number): number {
  function localHelper(value: number): number {
    return value + input;
  }
  return localHelper(input);
}

class LocalWorker {
  run(): number {
    function methodHelper(): number { return 1; }
    return methodHelper();
  }
}

interface UserShape {
  id: UserId;
}
type UserId = string;
enum Mode { One, Two }
namespace Tools {
  export function inside() { return 1; }
}

function café(): string {
  return "unicode";
}
EOF
  cat > "$repo/src/component.tsx" <<'EOF'
type Props = {
  title: string;
};

export function Panel(props: Props) {
  return <section>{props.title}</section>;
}

const InlineWidget = () => <span />;

class ClassWidget {
  render() {
    return <Panel title="ok" />;
  }
}

type PanelProps = Props;
enum DisplayMode { Compact, Full }
EOF
  cat > "$repo/src/module_case.mts" <<'EOF'
export function moduleEntry() {
  return 1;
}
EOF
  cat > "$repo/src/common_case.cts" <<'EOF'
const legacyValue = require('legacy');
EOF
  printf '/* Code generated; DO NOT EDIT. */const GENERATED_VALUE=1;function generatedFunction(){return GENERATED_VALUE;}\n' > "$repo/src/generated.min.ts"
  printf 'export function broken(\n' > "$repo/src/invalid_partial.ts"
  printf '' > "$repo/src/empty.ts"
  cat > "$repo/src/other.ts" <<'EOF'
export function OtherOnly() {
  return 1;
}
EOF
  cat > "$repo/src/target.ts" <<'EOF'
export function target() {
  return 1;
}
EOF
  ln -s target.ts "$repo/src/link.ts"
  python3 - <<'PY' > "$repo/src/large.ts"
print('export function Large() {')
print('  return 1;')
print('}')
print('// ' + 'x' * (1024 * 1024 + 1))
PY
  cat > "$repo/src/missing.ts" <<'EOF'
export function missing() {
  return 1;
}
EOF
  commit_all "$repo" '2026-05-01T00:00:00+0000' 'initial typescript symbol files'

  git -C "$repo" mv src/old-example.ts src/example.ts
  cat > "$repo/src/example.ts" <<'EOF'
// Supported TypeScript query subset fixture.
export const EXPORTED_FLAG = true;
let mutableCount = 1;

export function compute(input: number): number {
  function localHelper(value: number): number {
    return value + input;
  }
  return localHelper(input);
}

class LocalWorker {
  run(): number {
    function methodHelper(): number { return 1; }
    return methodHelper();
  }
}

interface UserShape {
  id: UserId;
}
type UserId = string;
enum Mode { One, Two }
namespace Tools {
  export function inside() { return 1; }
}

function café(): string {
  return "unicode";
}
EOF
  rm "$repo/src/missing.ts"
  commit_all "$repo" '2026-05-02T00:00:00+0000' 'expand typescript symbol functions'
}

make_rust_symbols() {
  repo="$FIX/rust-symbols"
  rm -rf "$repo"
  mkdir -p "$repo/src"
  setup_repo "$repo"

  cat > "$repo/src/old-example.rs" <<'EOF'
//! Module doc with Markdown-sensitive text: `code` | table.

pub const LIMIT: usize = 7;
pub static NAME: &str = "crate";

pub mod nested {
    pub struct Unit;
    pub struct Tuple(pub i32, pub i32);
    pub struct Record {
        pub value: i32,
    }

    pub enum Choice {
        First,
        Second(i32),
        Third { label: &'static str },
    }

    pub trait Render {
        fn render(&self);
        fn label(&self) -> &'static str {
            "label"
        }
    }

    impl Record {
        pub fn new(value: i32) -> Self {
            Self { value }
        }

        pub fn value(&self) -> i32 {
            self.value
        }
    }

    fn helper() {}
}

pub fn top_function() {}

mod external;

fn r#async() {}

const MARKDOWN_NAME: &str = "`code` | table";
EOF
  printf '' > "$repo/src/empty.rs"
  cat > "$repo/src/invalid_partial.rs" <<'EOF'
pub fn broken(
EOF
  cat > "$repo/src/generated.rs" <<'EOF'
// Code generated by local fixture; DO NOT EDIT.

pub struct Generated;
pub fn generated_function() {}
EOF
  cat > "$repo/src/macro_cfg.rs" <<'EOF'
#[cfg(feature = "unstable")]
pub fn cfg_only() {}

macro_rules! make_item {
    ($name:ident) => {
        pub fn $name() {}
    };
}

make_item!(from_macro);

pub trait DynTrait {
    fn from_trait(&self);
}
EOF
  cat > "$repo/src/unsupported.md" <<'EOF'
pub fn hidden() {}
EOF
  cat > "$repo/src/other.rs" <<'EOF'
pub fn other_only() {}
EOF
  cat > "$repo/src/target.rs" <<'EOF'
pub fn target() {}
EOF
  ln -s target.rs "$repo/src/link.rs"
  python3 - <<'PY' > "$repo/src/large.rs"
print('pub fn large() {}')
print('// ' + 'x' * (1024 * 1024 + 1))
PY
  cat > "$repo/src/missing.rs" <<'EOF'
pub fn missing() {}
EOF
  commit_all "$repo" '2026-05-01T00:00:00+0000' 'initial rust symbol files'

  git -C "$repo" mv src/old-example.rs src/example.rs
  rm "$repo/src/missing.rs"
  commit_all "$repo" '2026-05-02T00:00:00+0000' 'expand rust symbol functions'
}

make_rust_relationships() {
  repo="$FIX/rust-relationships"
  rm -rf "$repo"
  mkdir -p "$repo/src"
  setup_repo "$repo"

  cat > "$repo/src/relations.rs" <<'EOF'
use crate::tools::worker;

const LIMIT: usize = 1;

mod external;

mod inner {
    pub struct Record { value: i32 }

    impl Record {
        pub fn new(value: i32) -> Self { Self { value } }
        pub fn value(&self) -> i32 { self.value }
    }

    fn helper() { crate::missing::call(); }
}

fn top_function() {
    top_function();
    missing_value;
    receiver.method();
}

make_item!(Generated);
EOF
  commit_all "$repo" '2026-05-03T00:00:00+0000' 'initial rust relationship fixture'
}

make_symbol_line_history() {
  repo="$FIX/symbol-line-history"
  rm -rf "$repo"
  mkdir -p "$repo/src"
  setup_repo "$repo"

  cat > "$repo/src/current.zig" <<'EOF'
pub fn alpha() void {}

pub fn beta() void {}

fn gamma() void {}
EOF
  printf 'not zig\n' > "$repo/src/readme.txt"
  printf '' > "$repo/src/empty.zig"
  cat > "$repo/src/broken.zig" <<'EOF'
pub fn broken() void {
EOF
  cat > "$repo/src/target.zig" <<'EOF'
pub fn target() void {}
EOF
  ln -s target.zig "$repo/src/link.zig"
  commit_all "$repo" '2026-06-01T00:00:00+0000' 'initial current-line fixture files'

  cat > "$repo/src/current.zig" <<'EOF'
pub fn alpha() void {
    const value = 1;
    _ = value;
}

pub fn beta() void {}

fn gamma() void {}
EOF
  commit_all "$repo" '2026-06-02T00:00:00+0000' 'expand alpha fixture function'

  cat > "$repo/src/current.zig" <<'EOF'
// current-line fixture comment outside symbols
pub fn alpha() void {
    const value = 1;
    _ = value;
}

pub fn beta() void {
    return;
}

fn gamma() void {}
EOF
  commit_all "$repo" '2026-06-03T00:00:00+0000' 'shift lines and expand beta fixture function'
}

make_basic
make_edge
make_scope
make_lineage
make_symbols
make_zig_relationships
make_go_symbols
make_python_symbols
make_javascript_symbols
make_lua_symbols
make_typescript_symbols
make_rust_symbols
make_rust_relationships
make_symbol_line_history
rm -rf "$FIX/shallow" "$FIX/medium" "$FIX/partial" "$FIX/detached" "$FIX/linked" "$FIX/symbol-line-history-shallow" "$FIX/symbol-line-history-partial" "$FIX/go-symbols-shallow" "$FIX/go-symbols-partial" "$FIX/python-symbols-shallow" "$FIX/python-symbols-partial" "$FIX/javascript-symbols-shallow" "$FIX/javascript-symbols-partial" "$FIX/lua-symbols-shallow" "$FIX/lua-symbols-partial" "$FIX/typescript-symbols-shallow" "$FIX/typescript-symbols-partial" "$FIX/rust-symbols-shallow" "$FIX/rust-symbols-partial"
git clone -q --depth 1 "file://$FIX/basic" "$FIX/shallow"
git clone -q "$FIX/basic" "$FIX/medium"
printf 'local dirty note\n' >> "$FIX/medium/docs/guide.md"
git clone -q "$FIX/basic" "$FIX/partial"
git -C "$FIX/partial" config remote.origin.promisor true
git clone -q --no-hardlinks "$FIX/basic" "$FIX/detached"
# Keep main at the integration pin while the caller HEAD is older.
git -C "$FIX/detached" checkout -q --detach main~1
git -C "$FIX/basic" worktree add -q "$FIX/linked" HEAD
git clone -q --depth 1 "file://$FIX/symbol-line-history" "$FIX/symbol-line-history-shallow"
git clone -q "$FIX/symbol-line-history" "$FIX/symbol-line-history-partial"
git -C "$FIX/symbol-line-history-partial" config remote.origin.promisor true
git clone -q --depth 1 "file://$FIX/go-symbols" "$FIX/go-symbols-shallow"
git clone -q "$FIX/go-symbols" "$FIX/go-symbols-partial"
git -C "$FIX/go-symbols-partial" config remote.origin.promisor true
git clone -q --depth 1 "file://$FIX/python-symbols" "$FIX/python-symbols-shallow"
git clone -q "$FIX/python-symbols" "$FIX/python-symbols-partial"
git -C "$FIX/python-symbols-partial" config remote.origin.promisor true
git clone -q --depth 1 "file://$FIX/javascript-symbols" "$FIX/javascript-symbols-shallow"
git clone -q "$FIX/javascript-symbols" "$FIX/javascript-symbols-partial"
git -C "$FIX/javascript-symbols-partial" config remote.origin.promisor true
git clone -q --depth 1 "file://$FIX/lua-symbols" "$FIX/lua-symbols-shallow"
git clone -q "$FIX/lua-symbols" "$FIX/lua-symbols-partial"
git -C "$FIX/lua-symbols-partial" config remote.origin.promisor true
git clone -q --depth 1 "file://$FIX/typescript-symbols" "$FIX/typescript-symbols-shallow"
git clone -q "$FIX/typescript-symbols" "$FIX/typescript-symbols-partial"
git -C "$FIX/typescript-symbols-partial" config remote.origin.promisor true
git clone -q --depth 1 "file://$FIX/rust-symbols" "$FIX/rust-symbols-shallow"
git clone -q "$FIX/rust-symbols" "$FIX/rust-symbols-partial"
git -C "$FIX/rust-symbols-partial" config remote.origin.promisor true
