# Design and implementation notes

This file holds the deeper engineering notes behind [README.md](../README.md). The
research and decision record is in [xml-parser-plan.md](xml-parser-plan.md).

## Conformance target

`sangue-xml` is a **non-validating XML 1.0 (Fifth Edition) processor with
Namespaces in XML 1.0**. It checks well-formedness and performs the internal
DTD subset obligations of XML 1.0 §5.1:

- process internal general entities, parameter entities at declaration
  boundaries, default attribute declarations, and attribute-list types;
- normalize attribute values (§3.3.3) and expand entity defaults when the
  declaration is read;
- reject parameter-entity references inside markup declarations in the internal
  subset (WFC PEs in Internal Subset);
- enforce exact `Char`, `NameStartChar`, `NameChar`, and QName rules from the
  fifth edition;
- detect well-formedness errors, including recursion, unparsed entity
  references, and external entity references in attribute values.

Out of scope: DTD validity constraints (content models, ID/IDREF,
standalone validity constraints), XML 1.1, XSD/XPath/XInclude/C14N, and
external DTD/entity resolution.

## Layers

| File | Responsibility |
|---|---|
| `decode.blood` | Appendix F encoding detection (UTF-8, UTF-16 LE/BE with or without BOM, US-ASCII, ISO-8859-1), BOM stripping, strict decoding, XML `Char` validation, §2.11 EOL normalization |
| `names.blood` | `NameStartChar` / `NameChar` / NCName ranges, UTF-8 scalar scanning, QName splitting |
| `parse.blood` | Parser state machine: prolog/document grammar, elements, attributes, namespaces, CDATA/comments/PIs, character/entity references, internal DTD subset (`ELEMENT`, `ATTLIST`, `ENTITY`, `NOTATION`), entity frames and expansion budgets, error positions |
| `doc.blood` | Read-only `Document`: flat preorder node tape plus shared attribute table, navigation and lookup methods, positions |
| `write.blood` | Serializer with text/attribute escaping and regenerated namespace declarations |
| `xml.blood` | Public entry points (`parse`, `parse_bytes`, `parse_with`, `parse_bytes_with`, `write`, `write_with`) |
| `error.blood` | `Error`, `ErrorCode`, `LimitKind`, `Show` implementation, line/column helper |
| `options.blood` | `Options`, `WriteOptions`, `ExternalEntities` |

## How parsing works

1. **Normalize.** `normalize` checks `max_input_bytes`, detects the encoding
   (UTF-32 is rejected explicitly), decodes to UTF-8, validates XML `Char`,
   strips a BOM, and turns CRLF/CR into LF. Line starts are recorded for
   positions. All offsets, lines, and columns in errors and nodes refer to this
   normalized text.
2. **Frames.** The parser reads from a stack of `Frame`s. The bottom frame is
   the document; pushing a frame for an internal entity instantiates its
   replacement text. Because tokens are scanned only within the top frame,
   constructs cannot begin in one entity and end in another, and an entity
   frame must close with the element depth it opened at (WFC Parsed Entity).
   Parameter entities use the same stack with a leading and trailing space
   (§4.4.8).
3. **Entity replacement construction.** Entity values expand character
   references immediately, bypass general entity references as literal
   `&name;` text, and reject parameter-entity references in internal-subset
   declarations. The five predefined entities are seeded as internal entities
   with their character-reference replacement texts (`lt`: `&#60;`, `amp`:
   `&#38;`, ...), so references in content and in attribute values follow the
   same rules. `lt` and `amp` redeclarations must be the single escaped
   character reference; other predefined redeclarations are accepted and keep
   the predefined behavior.
4. **Attributes.** Attribute literals are first normalized in a helper that
   expands references, maps literal whitespace to spaces, and rejects `<`.
   Non-CDATA declared types then collapse space runs and trim (§3.3.3).
   Attribute entity expansion is recursive with a depth check, the WFC no-`<`
   rule, external-entity fatal errors, and expansion accounting. ATTLIST
   defaults are normalized when the declaration is read, so an entity must be
   declared before it is used there (WFC Entity Declared).
5. **Namespaces.** A `std.SecureMap<str, str>` (fixed SipHash key) holds the
   current prefix bindings, with a save stack for shadowing and default
   namespace unbinding. Namespace declarations on an element are applied
   before any element or attribute QName on that element is resolved,
   regardless of their position in the tag. Reserved prefixes/URIs,
   `xmlns:p=""` (namespace 1.0), duplicate raw names, and duplicate expanded
   names are rejected. End tags must match the full QName, prefix included.
6. **Duplicates.** Small attribute lists use a pairwise check; lists over 16
   attributes are sorted by a SipHash-64 of the key and compared only inside
   equal-hash runs. This avoids quadratic comparisons of attacker-chosen names,
   including the raw-name and expanded-name checks.
7. **Limits and budgets.** Limits live in `Options` (`u32` fields keep the
   struct 48 bytes and `Copy`). Entity expansion is charged per frame/entity
   expansion: a hard byte cap plus an amplification cap (expanded vs input)
   active after `entity_activation_bytes`. No recursive native call is driven
   by input depth; element nesting, DTD entity frames, and content-model
   recursion are bounded explicitly.
8. **Document.** Nodes are stored in a single `Vec<NodeRec>` in preorder with
   parent/first-child/next-sibling indices stored as `index + 1`, and
   attributes in a shared `Vec<Attr>` (each element stores its attribute
   range). Nodes own their resolved names and decoded values; short strings are
   inline in Blood's `str` representation. Positions store the normalized byte
   offset; line and scalar column are computed on demand from `line_starts`.
9. **Writer.** The serializer walks top-level nodes in document order. It
   tracks prefix bindings in a scope stack and emits `xmlns` declarations when
   an element or attribute needs a binding that is not in scope (including
   `xmlns=""` to exit a default namespace). Text escapes `& < >` and CR;
   attributes escape `& < > "` and tab/LF/CR. It is not canonical XML and does
   not preserve the DOCTYPE, entity declarations, or CDATA sections.

## Security notes

- The library has `caps: []` and performs no I/O. External entities and
  external DTD subsets are never read. Under `.Notify` (default), an external
  entity reference in content becomes a `SkippedEntity` node (XML 1.0 §4.4.3
  requirement to inform the application) and the writer emits `&name;`.
  `.Forbid` turns any external subset or entity reference into an error.
  External entity references in attribute values are always fatal.
- Entity expansion budget defaults: 8 MiB activation threshold, 100x
  amplification cap, 64 MiB absolute expanded-byte cap, 32 nested expansions,
  4096 declarations. Recursion is rejected by scanning active entity frames
  and the attribute expansion stack.
- Structural limits default to 256 MiB input, depth 1024, 1,000,000 nodes,
  1024 attributes per element, 8 KiB names, 16 MiB tokens.
- `std.SecureMap` with a fixed SipHash key protects namespace prefixes and DTD
  name tables; attribute duplicate detection uses SipHash-64 keys before
  comparing names. All maps are bounded by the structural limits.

## Deliberate deviations from the plan

- The public API exposes the full-document `parse`/`parse_bytes` entry points
  and the `Document` tree. The incremental chunk-push `Reader` API and
  `ParseScratch` reuse were not added in this version; the parser internally
  keeps the entity frame stack and can be lifted into a push API later.
- `parse_into`-style buffer reuse was not implemented.
- The CLI implements `check`, `format`, and `bench`; the debug `events` command
  from the plan was not added.
- Performance work was limited to bounded structures and simple scalar
  scanning loops; SIMD fast paths are not implemented yet. `blood bench`
  microbenchmarks live in `bench_tests.blood`.
- Only the plan was written before implementation; this file replaces the
  planned "fill in benchmarks" section once measurements are recorded below.

## Conformance results

Results are recorded from `scripts/run-w3c-suite.ps1` against the W3C XML
Conformance Test Suite (`xmlts20130923`). Tests are filtered by the catalog's
metadata: XML 1.1 tests (`VERSION="1.1"`, `RECOMMENDATION="NS1.1"` or
`XML1.1`), pre-fifth-edition tests (`EDITION` without `5`), and
`NAMESPACE="no"` tests (namespace-unaware parser tests) are skipped. Tests
whose `ENTITIES` attribute is not `none` may be accepted even when `not-wf`
because this parser reads no external entities (xmlconf `testcases.dtd`).

Run on 2026-12-30 with `scripts/run-w3c-suite.ps1` against
`xmlts20130923` (Windows arm64, Blood 0.0.28, optimized CLI build). After
deduplicating catalogs the runner collected **2,238 tests**: 1,252 `not-wf`,
766 `valid`, 188 `invalid`, and 32 `error`.

| Outcome | Count | Notes |
|---|---:|---|
| Passed | 1,397 | all gated `not-wf` rejected and `valid` accepted |
| Skipped by metadata | 591 | editions 1-4 = 313, XML 1.1 = 272, `NAMESPACE="no"` = 6 |
| Allowed (not gated) | 49 | 48 `not-wf` accepted with `ENTITIES != none` (this parser reads no external entities); 1 `valid` rejected with `ENTITIES="parameter"` (`sun/valid/not-sa03.xml`, which needs an external parameter entity) |
| Failures | **0** | |
| `invalid` (not gated) | 175 accepted, 0 rejected | a non-validating parser must accept `invalid` tests |
| `error` (not gated) | 18 accepted, 8 rejected | either outcome is allowed |

Notes and gaps:

- The core catalog pulls in the Namespaces 1.0/1.1 catalogs; deduplication
  keeps each test once (51 duplicate entries removed).
- The runner does not compare canonical `OUTPUT` forms required by some
  `valid` tests (Second/Third Canonical Form); it checks acceptance/rejection
  only. A canonical-form comparison is a possible follow-up.
- Legacy encodings (Shift_JIS, EUC-JP, ISO-2022-JP) and UTF-32 are out of
  scope for v1 and are not separately counted in the skip table above.
- The 6 `NAMESPACE="no"` tests are explicitly for namespace-unaware
  processors; `sangue-xml` is always namespace-aware.
- The 48 allowed `not-wf` acceptances are documents whose well-formedness
  error can only be seen by reading external entities or parameter entities;
  the suite permits a non-validating processor that does not read them to
  accept those documents.


## Benchmarks

The CLI results below were measured on 2026-12-30 with Blood 0.0.28 on Windows
arm64 using an optimized build and `sangue-xml bench <file> <iterations>`.
The large catalog contained 8,162,764 bytes, 50,000 items, 750,002 nodes,
350,001 elements, and 150,001 attributes.

| Workload | Run | parse | write |
|---|---|---:|---:|
| `catalog-large.xml` (3 iterations) | run 1 | 1,414 ms total (~471 ms/iter, ~17.3 MB/s) | 158 ms total (~53 ms/iter) |
| `catalog-large.xml` (3 iterations) | run 2 | 1,314 ms total (~438 ms/iter, ~18.6 MB/s) | 141 ms total (~47 ms/iter) |
| `catalog-small.xml` (1,000 iterations, 116 bytes) | - | 4.1 ms total (~4.1 microseconds/parse) | 0.48 ms total (~0.48 microseconds/write) |

Microbenchmarks from 2027-01-01 (Windows arm64, Blood 0.0.29, `-O3`).
`blood bench -k bench_` uses a sample document with namespaces, attributes,
entities, CDATA, a comment, and a processing instruction.

| Benchmark | median ns/iter | p95 ns/iter | peak RSS |
|---|---:|---:|---:|
| `bench_parse_medium` | 12,100 | 45,700 | 11.4 MiB |
| `bench_roundtrip_medium` | 13,900 | 55,500 | 11.4 MiB |

Observations for a future optimization pass (not done in this version):

- Parsing is scalar byte-by-byte scanning with per-name/per-value UTF-8 copies;
  the document tape stores owned `str` fields. A SIMD text/name fast path and a
  shared string arena are the obvious next wins.
- Writing is already faster than parsing on the large catalog because the tape
  pre-resolves namespaces and has no validation work.
- Numbers vary with machine and allocations; treat them as a reproducible
  baseline via `scripts/verify.ps1 -BenchFile <file>`, not as a spec.
