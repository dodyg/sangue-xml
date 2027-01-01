# sangue-xml

A spec-compliant, non-validating [XML 1.0 (Fifth Edition)](https://www.w3.org/TR/xml/) + [Namespaces in XML 1.0](https://www.w3.org/TR/xml-names/) parser and writer, written in pure [Blood](https://blood-lang.org).

`sangue-xml` is a small library for real XML work: full well-formedness checking, the internal DTD subset obligations of a non-validating processor, a read-only document tree, positioned diagnostics, and a serializer. It is pure Blood — `caps: []`, no FFI, no I/O, no external dependencies — and it never fetches external entities or DTDs.

- **Spec-focused:** passes the gated W3C XML Conformance Test Suite run with 0 failures.
- **Complete well-formedness checking:** exact `Char` / `Name` ranges, namespaces, CDATA, comments, PIs, references, DTD declarations and entities.
- **Safe by default:** entity-expansion budgets, structural limits, no external I/O, typed errors instead of traps.
- **Pleasant to use:** one-call `parse` / `parse_bytes`, an immutable `Document` tree with namespace-aware navigation, and a clear `Error` with line, column, and offset.
- **Ready-to-use CLI:** `check`, `format`, and `bench`, plus an agent skill for coding assistants.

## Quick start

Add the library to a Blood package. While developing locally:

```blood
Package {
    name: "my-app"
    deps: [
        Dep { name: "sangue_xml", source: .Path { path: "../sangue-xml" } }
    ]
}
```

For a tagged Git release:

```powershell
blood pkg add github:dodyg/sangue-xml@v0.1.0 --name sangue_xml
```

Parse and inspect a document (namespace `sangue.xml`):

```blood
fn summarize(input: str) -> str fails { sangue.xml.Error } {
    let doc = sangue.xml.parse(input)?
    let .Some(root) = doc.root() else { return "no root" }
    let name: sangue.xml.QName = doc.name(root)
    let id: str = doc.attr(root, "id") ?? ""
    "root ${name.local} in '${name.uri}', id='${id}', children=${doc.child_count(root)}"
}
```

Use `parse_bytes` for data from a file, network, or stdin. It detects UTF-8, UTF-16 LE/BE (with or without BOM), US-ASCII, and ISO-8859-1, strips a BOM, and normalizes CRLF/CR to LF.

```blood
let doc = sangue.xml.parse_bytes(bytes)?
```

Serialize back to XML:

```blood
let out: str = sangue.xml.write(doc)
let with_decl: str = sangue.xml.write_with(doc, sangue.xml.WriteOptions { declaration: true })
```

### Handling errors

`parse*` fail with `sangue.xml.Error`:

```blood
try {
    let doc = sangue.xml.parse(input)?
    sangue.xml.write(doc)
} catch {
    e => "line ${e.line}, column ${e.column}: ${e.message}"
}
```

| Field | Meaning |
|---|---|
| `code` | `ErrorCode`, e.g. `.MismatchedTag`, `.DuplicateExpandedAttribute`, `.UndeclaredEntity`, `.LimitExceeded { limit }` |
| `offset` | 0-based byte offset in the normalized document text (BOM removed, LF line ends, UTF-8) |
| `line` | 1-based line number |
| `column` | 1-based Unicode scalar column |
| `message` | Human-readable diagnostic |

`Error` implements `std.Show`, so `"$e"` and interpolation work directly.

## Library API

Everything public is in namespace `sangue.xml`.

```blood
pub fn parse(src: str) -> Document fails { Error }
pub fn parse_bytes(bytes: [u8]) -> Document fails { Error }
pub fn parse_with(src: str, options: Options) -> Document fails { Error }
pub fn parse_bytes_with(bytes: [u8], options: Options) -> Document fails { Error }
pub fn write(doc: Document) -> str
pub fn write_with(doc: Document, options: WriteOptions) -> str
```

### Document tree

`Document` is a read-only, flat preorder tape of nodes plus a shared attribute table. `NodeId` handles stay valid for the document's lifetime.

```blood
let doc = sangue.xml.parse(input)?
let .Some(root) = doc.root() else { return }

let name: sangue.xml.QName = doc.name(root)   // { local, prefix, uri }
let kind: sangue.xml.NodeKind = doc.kind(root)

for child in doc.children(root) {
    if doc.kind(child) is .Text {
        // doc.value(child) is the decoded character data
    }
}
```

| Method | Returns |
|---|---|
| `root()`, `elements()`, `find(local)` | root id, all element ids, elements by local name |
| `kind(id)` | `Element`, `Text`, `Comment`, `Pi`, or `SkippedEntity` |
| `name(id)`, `local_name(id)`, `prefix(id)`, `namespace_uri(id)` | resolved names (`QName { local, prefix, uri }`) |
| `value(id)` | text/comment/PI data, or the entity name for `SkippedEntity` |
| `text(id)` | concatenation of direct `Text` children (decoded) |
| `first_child(id)`, `next_sibling(id)`, `parent(id)`, `children(id)`, `child_count(id)`, `child_at(id, index)` | tree walking |
| `attr_count(id)`, `attr_at(id, index)`, `attr(id, local)`, `attr_ns(id, uri, local)` | attributes (`attr` matches the local name in any namespace, in document order; `attr_ns` matches the exact namespace URI) |
| `position(id)` | `Position { offset, line, column }` in the normalized text |
| `node_count()`, `element_count()`, `attribute_count()`, `skipped_entity_count()`, `source()` | document totals and the normalized source text |

Namespace declarations (`xmlns`, `xmlns:*`) are resolved into element and attribute names and are not listed as attributes. Unprefixed attributes have an empty namespace URI; the `xml` prefix is always bound to `http://www.w3.org/XML/1998/namespace`. The writer regenerates namespace declarations as needed.

`NodeKind.SkippedEntity` represents an external entity reference that was recognized but not read (XML 1.0 §4.4.3): its `local_name(id)` / `value(id)` is the entity name, and the writer emits `&name;` again.

### Options and limits

`Options` is a `Copy` struct; override fields in a literal:

```blood
let doc = sangue.xml.parse_with(input, sangue.xml.Options {
    max_depth: 64u32
    external_entities: .Forbid
})?
```

| Field | Default | Meaning |
|---|---:|---|
| `max_input_bytes` | 268,435,456 | input size cap (bytes) |
| `max_depth` | 1024 | element nesting depth |
| `max_nodes` | 1,000,000 | nodes in `Document` |
| `max_attributes_per_element` | 1024 | attributes per start tag (including namespace declarations) |
| `max_name_bytes` | 8,192 | bytes per XML name |
| `max_token_bytes` | 16,777,216 | text run, comment, PI, CDATA, attribute value, declaration |
| `max_entity_depth` | 32 | nested entity expansion frames |
| `max_entity_declarations` | 4,096 | entities declared in the internal subset |
| `entity_activation_bytes` | 8,388,608 | expansion bytes before amplification checks apply |
| `entity_max_amplification` | 100 | expanded/input ratio cap |
| `max_entity_expansion_bytes` | 67,108,864 | hard expansion byte cap |
| `external_entities` | `.Notify` | `.Notify` reports external references as `SkippedEntity`; `.Forbid` errors |

All limit violations fail with an ordinary `Error` (`LimitExceeded`, `EntityBudgetExceeded`); the parser does not trap on malformed or hostile input. `Options` and `WriteOptions` also provide `.default()`.

## Scope and behavior

**In scope**

- XML 1.0 Fifth Edition as a **non-validating processor**, including the internal DTD subset obligations of §5.1: internal general and parameter entities, default attributes, attribute-value normalization, exact `Char` / `Name` ranges, EOL handling, XML declaration, comments, PIs, CDATA, character and predefined references, and exact start/end tag matching.
- **Namespaces in XML 1.0**: prefix scopes, default namespace rules, reserved `xml` / `xmlns`, QName validation, colon rules for PI targets, entity names, and notation names, duplicate detection by expanded name, `xmlns:p=""` rejected, end tags matched on the full QName.
- **Encodings:** UTF-8, UTF-16 LE/BE, US-ASCII, ISO-8859-1. Unsupported declared encodings fail cleanly with `UnsupportedEncoding`; UTF-32 is rejected.
- **External resources:** never fetched. Under the default `.Notify` policy, an external entity reference in content becomes a `SkippedEntity` node; `.Forbid` turns any external subset or entity reference into an error. External entity references in attribute values are always fatal (XML 1.0 §4.4.4).
- **Writer:** well-formed output with escaping and generated namespace declarations; comments and PIs are preserved. `WriteOptions { declaration: true }` adds `<?xml version="1.0"?>`. It is not canonical XML (C14N), and it does not preserve the DOCTYPE, entity declarations, or CDATA sections (CDATA becomes escaped text; internal entities are expanded).

**Out of scope:** DTD validity checking (content models, ID/IDREF, ...), XML 1.1, XSD/XPath/XInclude/C14N, external DTD/entity resolution, and legacy encodings beyond the four above.

## Packages

| Package | Path | Namespace / entry | Caps | Purpose |
|---|---|---|---|---|
| `sangue_xml` | root | `sangue.xml` | `[]` | pure parser, document tree, and writer |
| `sangue_xml.cli` | `cli/` | `sangue.xml.cli.main` | `.Fs`, `.Env`, `.Stdio` | `check`, `format`, `bench` |
| `sangue_xml.examples` | `examples/` | `sangue.xml.examples.main` | `.Stdio` | runnable usage example |

The root package depends on nothing and grants no capabilities. `workspace.blood` groups the root, `cli`, and `examples` and pins the compiler to [Blood 0.0.29](https://github.com/anomalyco/blood/releases/tag/v0.0.29).

## CLI

Build from the repository root:

```powershell
blood build sangue.xml.cli.main -o .\sangue-xml.exe
```

```powershell
.\sangue-xml.exe check input.xml       # ok <nodes> <elements> <attributes>, or an error and exit 1
Get-Content input.xml -Raw | .\sangue-xml.exe check
.\sangue-xml.exe format input.xml      # parse and write with an XML declaration
.\sangue-xml.exe bench big.xml 5       # parse_ns=... write_ns=... nodes=... bytes=...
```

Exit codes: `0` success, `1` invalid input or I/O failure, `2` usage error.

## Agent skill

Coding agents can use the packaged skill at [`.agents/skills/sangue-xml/SKILL.md`](.agents/skills/sangue-xml/SKILL.md), with a complete API cheat sheet in [`.agents/skills/sangue-xml/references/api.md`](.agents/skills/sangue-xml/references/api.md). It covers adding the dependency, parsing and navigating documents, options, errors, writer caveats, CLI commands, and repository verification.

To make it available to agents working in other projects on this machine, copy the skill folder into a shared skills directory:

```powershell
Copy-Item -Recurse .agents\skills\sangue-xml $HOME\.agents\skills\
```

[AGENTS.md](AGENTS.md) remains the short guide for agents working inside this repository.

## Conformance and tests

- **W3C XML Conformance Test Suite** (`xmlts20130923`): the gated run has 0 failures — 1,397 passed, 591 skipped by catalog metadata (XML 1.1, pre-fifth-edition tests, namespace-unaware tests), and 49 allowed outcomes for tests that need unread external entities. Run it with `scripts/run-w3c-suite.ps1` after downloading the suite outside the repo; details are in [docs/design.md](docs/design.md).
- **Blood unit tests:** `blood test` runs the decode, parser, namespace, DTD, entity, limit, writer, and error tests.
- **Full verification:** `pwsh -File scripts/verify.ps1` (runs `blood check`, `lint`, `test`, builds the CLI, runs the W3C suite, and benchmarks when paths are present).

The research and decision record is in [docs/xml-parser-plan.md](docs/xml-parser-plan.md); implementation notes, conformance results, and benchmark numbers are in [docs/design.md](docs/design.md).

## License

MIT. See [LICENSE](LICENSE).
