# Tree-sitter contributor map

Use this map to find the relevant contract or evidence before changing a
provider. The records below preserve decisions and measurements made at the
stated time. Their future plans, deferrals, commands and PASS results are not
current implementation status or proof that a present checkout passes. In
particular, a test-only proof does not establish runtime support. Check the
[developer guide](developer-guide.md) and the implementation for current
provider support and validation requirements.

## Current contributor tasks

- For provider lanes, vendored proof wiring, query contracts or proof aggregate
  changes, run `zig build validate-all`. For docs-only changes, the developer
  guide specifies `zig build validate`; follow its close-out instructions too.
- For a query change, start with the applicable query contract and fixtures in
  the table, then check the corresponding `src/queries/` and tests. Run the
  affected query and symbol proof steps defined in `build.zig`, in addition to
  the aggregate gate above; TypeScript and TSX have separate steps. Go and Zig
  have no query-contract record in this set; use their extraction evidence and
  implementation instead.
- Keep fixture and validation evidence privacy-safe: use project-relative paths
  and omit private paths, raw private reports, remote URLs, author identities,
  commit messages and source from sibling repositories. The five query-contract
  records describe their fixture paths and evidence under this convention.
- For source updates, inspect the relevant import record, the pinned files and
  `PROVENANCE.md` under `third_party/`, and
  [third-party notices](../THIRD_PARTY_NOTICES.md). Admission reviews describe
  the original gates, not permission to change a dependency or its licence.
- Proof records document the tested subset, caveats and boundary at that time.
  Re-run applicable checks for the current change rather than treating recorded
  results as current evidence.

## Language and task routing

A dash means there is no separate record of that kind in this collection, not
that the task or runtime support is absent. TypeScript includes TSX; JavaScript
includes JSX where described by its records.

| Language | Admission | Source and provenance evidence | Build proof | Query contract | Symbol proof |
| --- | --- | --- | --- | --- | --- |
| Go | [review](tree-sitter-go-grammar-admission.md) | [import](tree-sitter-go-source-import-evidence.md) | [build](tree-sitter-go-offline-build-proof.md) | - | [symbols](tree-sitter-go-symbol-extraction-proof.md) |
| JavaScript | [review](tree-sitter-javascript-grammar-admission.md) | [import](tree-sitter-javascript-source-import-evidence.md) | [build](tree-sitter-javascript-offline-build-proof.md) | [query](tree-sitter-javascript-query-contract.md) | [symbols](tree-sitter-javascript-symbol-extraction-proof.md) |
| Lua | [review](tree-sitter-lua-grammar-admission.md) | [import](tree-sitter-lua-source-import.md) | [build](tree-sitter-lua-build-proof.md) | [query](tree-sitter-lua-query-contract.md) | [symbols](tree-sitter-lua-symbol-extraction-proof.md) |
| Python | [review](tree-sitter-python-grammar-admission.md) | [import](tree-sitter-python-source-import-evidence.md) | [build](tree-sitter-python-offline-build-proof.md) | [query](tree-sitter-python-query-contract.md) | [symbols](tree-sitter-python-symbol-extraction-proof.md) |
| Rust | [review](tree-sitter-rust-grammar-admission.md) | [import](tree-sitter-rust-source-import.md) | [build](tree-sitter-rust-build-proof.md) | [query](tree-sitter-rust-query-contract.md) | - |
| TypeScript and TSX | [review](tree-sitter-typescript-grammar-admission.md) | [import](tree-sitter-typescript-source-import-evidence.md) | [build](tree-sitter-typescript-build-proof-evidence.md) | [query](tree-sitter-typescript-query-contract.md) | [symbols](tree-sitter-typescript-symbol-extraction-proof.md) |
| Zig | [provider spike](tree-sitter-zig-provider-spike.md) | [core and Zig import](tree-sitter-source-import-evidence.md) | [compile proof](tree-sitter-source-import-evidence.md#non-product-compile-proof) | - | [symbol proof](tree-sitter-source-import-evidence.md#test-only-zig-current-symbol-extraction-proof); [relation feasibility](tree-sitter-zig-relation-feasibility-proof.md) |

## Cross-language records

- [Dependency review and vendoring plan](tree-sitter-dependency-vendoring-plan.md)
  and [vendoring readiness gate](tree-sitter-vendoring-readiness.md): historical
  candidate decisions, legal and provenance requirements and import planning.
- [Multi-language and query strategy](tree-sitter-multi-language-query-strategy.md):
  historical strategy, language admission and query considerations.

These records retain their original pinned versions, links, legal details and
proof limitations. Consult the imported provenance and current code when
historical recommendations differ from the present checkout.
