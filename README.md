# sangue-xml

A spec-compliant, non-validating [XML 1.0](https://www.w3.org/TR/xml/) + [Namespaces 1.0](https://www.w3.org/TR/xml-names/) parser and writer written in [Blood](https://blood-lang.org).

`sangue-xml` gives you a pure-Blood parser with full well-formedness checking, the internal DTD subset (internal entities, default attributes, attribute-value normalization), a small read-only document tree, clear positioned errors, and a writer. The library has no host capabilities, no FFI, and no external dependencies, and it never fetches external entities or DTDs.

## Quick start

Add the library to your package manifest. While developing locally:

```blood
Package {
    name: "my-app"
    deps: [
        Dep { name: "sangue_xml", source: .Path { path: "../sangue-xml" } }
    ]
}
```

For a tagged Git release, use a Git source or:

```powershell
blood pkg add github:dodyg/sangue-xml@v0.1.0 --name sangue_xml
```

Parse and read a document (namespace `sangue.xml`):

```blood
fn summarize(input: str) -> str fails { sangue.xml.Error } {
    let doc = sangue.xml.parse(input)?
    let .Some(root) = doc.root() else { return "no root" }
    let qn: sangue.xml.QName = doc.name(root)
    let id: str = doc.attr(root, "id") ?? ""
    "root ${qn.local} in '${qn.uri}', id='${id}', children=${doc.child_count(root)}"
}
```

Parse bytes from a file, network, or stdin with `parse_bytes`; it detects UTF-8, UTF-16 (LE/BE, with or without BOM), US-ASCII, and ISO-8859-1, strips a BOM, and normalizes CRLF/CR line endings.

```blood
let doc = sangue.xml.parse_bytes(bytes)?
```

Round-trip with the writer:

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
| `code` | `ErrorCode` such as `.MismatchedTag`, `.DuplicateAttribute`, `.UndeclaredEntity`, `.LimitExceeded { limit }` |
| `offset` | 0-based byte offset in the normalized document text (BOM removed, LF line ends, UTF-8) |
| `line` | 1-based line number |
| `column` | 1-based Unicode scalar column |
| `message` | Human-readable diagnostic |

`Error` implements `std.Show`, so interpolation and `blood show` work nicely.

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

Navigation and inspection:

| Method | Returns |
|---|---|
| `root()`, `elements()`, `find(local)` | root id, all element ids, elements by local name |
| `kind(id)` | `Element`, `Text`, `Comment`, `Pi`, or `SkippedEntity` |
| `name(id)`, `local_name(id)`, `prefix(id)`, `namespace_uri(id)` | resolved names |
| `value(id)` | text/comment/PI data, or the entity name for `SkippedEntity` |
| `text(id)` | concatenation of direct `Text` children (decoded) |
| `first_child(id)`, `next_sibling(id)`, `parent(id)`, `children(id)`, `child_count(id)`, `child_at(id, index)` | tree walking |
| `attr_count(id)`, `attr_at(id, index)`, `attr(id, local)`, `attr_ns(id, uri, local)` | attributes |
| `position(id)` | `Position { offset, line, column }` in the normalized text |
| `node_count()`, `element_count()`, `attribute_count()`, `skipped_entity_count()`, `source()` | document totals and normalized text |

Namespace declarations (`xmlns`, `xmlns:*`) are resolved into element and attribute names and are not listed as attributes. Unprefixed attributes have an empty namespace URI. The writer regenerates namespace declarations as needed.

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

All limit violations fail with an ordinary `Error` (`LimitExceeded`, `EntityBudgetExceeded`); the parser does not trap on malformed or hostile input.

### What is in scope

- **XML 1.0 Fifth Edition, non-validating processor**, including the internal DTD subset obligations of §5.1: internal general and parameter entities, default attributes, attribute-value normalization, exact `Char`/`Name` ranges, EOL handling, XML declaration, comments, PIs, CDATA, character/predefined references, and exact start/end tag matching.
- **Namespaces in XML 1.0**: prefix scopes, default namespace rules, reserved `xml`/`xmlns`, QName validation, duplicate detection by expanded name, `xmlns:p=""` rejected, end tags matched on the full QName.
- **Encodings:** UTF-8, UTF-16 LE/BE (with or without BOM), US-ASCII, ISO-8859-1. Unsupported declared encodings fail cleanly.
- **External resources:** never fetched. Under the default `.Notify` policy, an external entity reference becomes a `SkippedEntity` node and the writer preserves `&name;`; external entity references in attribute values are always fatal (XML 1.0 §4.4.4).
- **Writer:** well-formed output with escaping and generated namespace declarations. `WriteOptions { declaration: true }` adds `<?xml version="1.0"?>`. It is not canonical XML (C14N), and it does not preserve the DOCTYPE, entity declarations, or CDATA sections (CDATA becomes escaped text; internal entities are expanded).

Out of scope: DTD validity checking (content models, ID/IDREF, ...), XML 1.1, XSD/XPath/XInclude/C14N, external DTD/entity resolution, and legacy encodings beyond the four above.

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

## Conformance and tests

- **W3C XML Conformance Test Suite** (`xmlts20130923`): the gated run has 0 failures — 1,397 passed, 591 skipped by catalog metadata (XML 1.1, pre-fifth-edition tests, namespace-unaware tests), and 49 allowed outcomes for tests that need unread external entities. Run it with `scripts/run-w3c-suite.ps1` after downloading the suite outside the repo; details are in [docs/design.md](docs/design.md).
- **Blood unit tests:** `blood test` runs the decode, parser, namespace, DTD, entity, limit, and writer tests.
- **Full verification:** `pwsh -File scripts/verify.ps1`.

The design and research that led here are in [docs/xml-parser-plan.md](docs/xml-parser-plan.md); implementation notes and benchmark results are in [docs/design.md](docs/design.md).

## License

MIT. See [LICENSE](LICENSE).
