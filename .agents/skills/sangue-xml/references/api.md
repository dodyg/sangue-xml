# sangue-xml API reference

Namespace: `sangue.xml`. Package: `sangue_xml` (root of the repository), `caps: []`, version `0.1.0`.
All functions below are used as qualified names (`sangue.xml.parse(...)`) or through `Document` methods (`doc.root()`, etc.).

## Entry points

```blood
pub fn parse(src: str) -> Document fails { Error }
pub fn parse_bytes(bytes: [u8]) -> Document fails { Error }
pub fn parse_with(src: str, options: Options) -> Document fails { Error }
pub fn parse_bytes_with(bytes: [u8], options: Options) -> Document fails { Error }
pub fn write(doc: Document) -> str
pub fn write_with(doc: Document, options: WriteOptions) -> str
pub fn Options.default() -> Options
pub fn WriteOptions.default() -> WriteOptions
```

`parse*` may fail with `Error`; `write*` cannot fail.

## Types

```blood
@repr(u8) @derive(Copy, Eq, Show)
pub enum NodeKind { Element, Text, Comment, Pi, SkippedEntity }

@derive(Copy, Eq)
pub struct NodeId { .. }                 // opaque handle; index inside its Document

@derive(Eq, Show)
pub struct QName { pub local: str, pub prefix: str, pub uri: str }

@derive(Eq, Show)
pub struct Attr { pub local: str, pub prefix: str, pub uri: str, pub value: str }

@derive(Copy, Eq, Show)
pub struct Position { pub offset: u64, pub line: u64, pub column: u64 }

@derive(Copy)
pub struct Options {
    pub max_input_bytes: u32 = 268_435_456
    pub max_depth: u32 = 1024
    pub max_nodes: u32 = 1_000_000
    pub max_attributes_per_element: u32 = 1024
    pub max_name_bytes: u32 = 8_192
    pub max_token_bytes: u32 = 16_777_216
    pub max_entity_depth: u32 = 32
    pub max_entity_declarations: u32 = 4_096
    pub entity_activation_bytes: u32 = 8_388_608
    pub entity_max_amplification: u32 = 100
    pub max_entity_expansion_bytes: u32 = 67_108_864
    pub external_entities: ExternalEntities = ExternalEntities.Notify
}

@derive(Copy)
pub struct WriteOptions { pub declaration: bool = false }

@repr(u8) @derive(Copy, Eq, Show)
pub enum ExternalEntities { Notify, Forbid }
```

`NodeKind`:

- `Element` — `name(id)` returns its QName; `text(id)` concatenates direct `Text` children.
- `Text` — `value(id)` is decoded character data (CDATA sections are also `Text`).
- `Comment` — `value(id)` is the body between `<!--` and `-->`.
- `Pi` — `local_name(id)` is the target, `value(id)` is the data after the separating whitespace.
- `SkippedEntity` — an external entity reference recognized but not read (XML 1.0 §4.4.3); `local_name(id)` / `value(id)` is the entity name.

## Document methods

```blood
// Totals and source
pub fn Document.node_count(d: Document) -> u64
pub fn Document.element_count(d: Document) -> u64
pub fn Document.attribute_count(d: Document) -> u64
pub fn Document.skipped_entity_count(d: Document) -> u64
pub fn Document.source(d: Document) -> str          // normalized UTF-8 text (BOM removed, LF line ends)

// Search
pub fn Document.root(d: Document) -> Option<NodeId>       // first top-level element
pub fn Document.elements(d: Document) -> Vec<NodeId>      // all elements, document order
pub fn Document.find(d: Document, local: str) -> Vec<NodeId> // elements matching local name, any namespace

// Node inspection
pub fn Document.kind(d: Document, id: NodeId) -> NodeKind
pub fn Document.name(d: Document, id: NodeId) -> QName
pub fn Document.local_name(d: Document, id: NodeId) -> str
pub fn Document.prefix(d: Document, id: NodeId) -> str
pub fn Document.namespace_uri(d: Document, id: NodeId) -> str
pub fn Document.value(d: Document, id: NodeId) -> str
pub fn Document.text(d: Document, id: NodeId) -> str      // concatenated direct Text children

// Tree walking
pub fn Document.first_child(d: Document, id: NodeId) -> Option<NodeId>
pub fn Document.next_sibling(d: Document, id: NodeId) -> Option<NodeId>
pub fn Document.parent(d: Document, id: NodeId) -> Option<NodeId>
pub fn Document.children(d: Document, id: NodeId) -> Vec<NodeId>
pub fn Document.child_count(d: Document, id: NodeId) -> u64
pub fn Document.child_at(d: Document, id: NodeId, index: u64) -> Option<NodeId>

// Attributes (namespace declarations are not exposed)
pub fn Document.attr_count(d: Document, id: NodeId) -> u64
pub fn Document.attr_at(d: Document, id: NodeId, index: u64) -> Option<Attr>
pub fn Document.attr(d: Document, id: NodeId, local: str) -> Option<str>              // first local-name match, any namespace
pub fn Document.attr_ns(d: Document, id: NodeId, uri: str, local: str) -> Option<str> // exact namespace + local

// Position in the normalized text
pub fn Document.position(d: Document, id: NodeId) -> Position
```

`NodeId` values are only valid for the document that produced them. `kind`, `name`, `value`, `text`, and `position` assume a valid id from that document; `root`, `first_child`, `next_sibling`, `parent`, `child_at`, `attr_at`, `attr`, `attr_ns` return `Option`.

## Errors

```blood
@derive(Eq)
pub struct Error {
    pub code: ErrorCode
    pub offset: u64     // 0-based byte offset in normalized text
    pub line: u64       // 1-based
    pub column: u64     // 1-based Unicode scalar column
    pub message: str
}

@repr(u8) @derive(Copy, Eq, Show)
pub enum LimitKind {
    InputBytes, Depth, Nodes, Attributes, NameBytes, TokenBytes,
    EntityDepth, EntityDeclarations, EntityExpansion
}

@derive(Copy, Eq, Show)
pub enum ErrorCode {
    InvalidUtf8, InvalidUtf16, InvalidEncoding, UnsupportedEncoding, InvalidChar,
    InvalidDecl, UnsupportedVersion, InvalidName, InvalidReference,
    MalformedTag, MalformedAttribute, MalformedComment, MalformedPi, MalformedCdata,
    MalformedDoctype, MalformedDtd,
    MismatchedTag, NoRootElement, MultipleRootElements, ContentAfterRoot,
    DuplicateAttribute, DuplicateExpandedAttribute,
    UndeclaredEntity, RecursiveEntity, UnparsedEntityReference,
    ExternalEntityInAttribute, ExternalEntityForbidden,
    InvalidNamespace, UndeclaredPrefix, ReservedPrefix,
    LimitExceeded { limit: LimitKind }, EntityBudgetExceeded
}
```

Representative codes:

| Code | Cause |
|---|---|
| `InvalidUtf8`, `InvalidUtf16`, `InvalidEncoding`, `UnsupportedEncoding` | bad byte sequence or unsupported/mismatched declared encoding |
| `InvalidChar` | a character outside XML 1.0 `Char` (e.g. NUL, `&#0;`, `U+FFFE`) |
| `InvalidDecl`, `UnsupportedVersion` | malformed XML declaration or version not `1.x` |
| `InvalidName`, `InvalidReference`, `MalformedTag`, `MalformedAttribute` | lexical or syntax violations |
| `MalformedComment`, `MalformedPi`, `MalformedCdata`, `MalformedDoctype`, `MalformedDtd` | construct-specific syntax/WF errors |
| `MismatchedTag`, `NoRootElement`, `MultipleRootElements`, `ContentAfterRoot` | document structure errors |
| `DuplicateAttribute`, `DuplicateExpandedAttribute` | repeated raw name or repeated `{namespace, local}` name |
| `UndeclaredEntity`, `RecursiveEntity`, `UnparsedEntityReference` | entity resolution errors |
| `ExternalEntityInAttribute`, `ExternalEntityForbidden` | external reference not allowed / `.Forbid` policy |
| `InvalidNamespace`, `UndeclaredPrefix`, `ReservedPrefix` | namespace/QName violations |
| `LimitExceeded { limit }`, `EntityBudgetExceeded` | configured limit or entity expansion budget |

`Error` implements `std.Show`, so `"$e"` produces `line L, column C: message`.

## Options notes

- `max_input_bytes` is checked before decoding and while parsing.
- `max_depth` counts open elements (empty-element tags count at their nesting level).
- `max_attributes_per_element` includes namespace declarations; DTD default attributes also count.
- `max_token_bytes` bounds text runs, comments, PI data, CDATA sections, attribute values, and DTD declaration payloads.
- `external_entities`:
  - `.Notify` (default): no I/O ever; external entity references in content become `SkippedEntity` nodes; external DTD subsets are ignored; external entity references in attribute values are fatal (`ExternalEntityInAttribute`).
  - `.Forbid`: any external subset or external entity reference is an error (`ExternalEntityForbidden`).
- `entity_activation_bytes`, `entity_max_amplification`, `max_entity_expansion_bytes`, `max_entity_depth`, and `max_entity_declarations` bound internal entity expansion and recursion.

## Recipes

### Walk every element and read an attribute

```blood
fn ids_of(doc: sangue.xml.Document) -> Vec<str> {
    let out: Vec<str> = []
    for id in doc.elements() {
        if doc.attr_ns(id, "urn:demo", "id") is .Some(v) {
            out.push(v)
        }
    }
    out
}
```

### Recursively collect text

```blood
fn collect_text(doc: sangue.xml.Document, id: sangue.xml.NodeId, mut out: str) {
    if doc.kind(id) is .Text {
        let v: str = doc.value(id)
        out.push(v)
        return
    }
    for child in doc.children(id) {
        collect_text(doc, child, mut out)
    }
}
```

### Read a file (program/CLI only)

```blood
fn parse_file(path: str) -> sangue.xml.Document fails { sangue.xml.Error } needs { std.sys.Fs } {
    let bytes: Vec<u8> = std.sys.Fs.read(path)?
    let d: sangue.xml.Document = sangue.xml.parse_bytes(bytes.view_of())?
    d
}
```

(Requires the `.Fs` capability on the package/function layer; the library itself needs none.)

### Validate a document and report the first error

```blood
fn check(input: str) -> str {
    try {
        let doc: sangue.xml.Document = sangue.xml.parse(input)?
        let line: str = "ok "
        line.push_u64(doc.node_count())
        line
    } catch {
        e => "line ${e.line}, column ${e.column}: ${e.message}"
    }
}
```

### Parse with a stricter profile

```blood
let doc = sangue.xml.parse_with(input, sangue.xml.Options {
    max_depth: 128u32
    max_attributes_per_element: 256u32
    external_entities: .Forbid
})?
```

## Behavior details and pitfalls

- **Document is immutable.** Build a new serialization with `write`; there is no mutation API.
- **Namespaces are always processed.** Element and attribute names are resolved; `xmlns*` attributes are not in `attr_*`; unprefixed attributes have `uri == ""`; `xmlns:p=""` is rejected (Namespaces 1.0); duplicate expanded attribute names are rejected.
- **Namespace-well-formed colon rules:** colons are rejected in PI targets, entity names, and notation names. Element/attribute names must be valid QNames (zero or one colon); DTD `ELEMENT`/`ATTLIST` declaration names may be prefixed.
- **Internal DTD subset is processed.** Internal entities, parameter entities at declaration boundaries, default attributes, and attribute-type normalization are applied. Parameter-entity references inside declarations of the internal subset are rejected (WFC PEs in Internal Subset). Default attribute values are expanded when the `ATTLIST` is read.
- **External resources are never read.** Default `.Notify`; references in content become `SkippedEntity`; the writer emits them as `&name;`.
- **Writer caveats:** not C14N; does not preserve DOCTYPE, entity declarations, or CDATA; expands internal entities; regenerates namespace declarations; escapes text (`& < >` and CR) and attributes (`& < > "`, tab, LF, CR).
- **Supported encodings:** UTF-8, UTF-16 LE/BE, US-ASCII, ISO-8859-1; UTF-32 and legacy encodings are rejected.
- **No DTD validity checking, XML 1.1, XSD, XPath, XInclude, or C14N.**

## CLI reference

```powershell
blood build sangue.xml.cli.main -o .\sangue-xml.exe

.\sangue-xml.exe check input.xml          # ok <nodes> <elements> <attributes>; exit 1 on invalid
Get-Content input.xml -Raw | .\sangue-xml.exe check
.\sangue-xml.exe format input.xml         # parse and write with <?xml version="1.0"?>
.\sangue-xml.exe bench big.xml 5          # parse_ns=<u64> write_ns=<u64> nodes=<u64> bytes=<u64>
.\sangue-xml.exe --version
```

Exit codes: `0` success, `1` invalid input or I/O failure, `2` usage error. Diagnostics go to stderr as `sangue-xml: <path or <stdin>>:<line>:<column>: error: <message>`.

## Repository verification

```powershell
blood check
blood lint
blood test
blood build sangue.xml.cli.main -o .\sangue-xml.exe
pwsh -File scripts\run-w3c-suite.ps1 -Exe .\sangue-xml.exe -SuiteDir <xmlconf-folder>
pwsh -File scripts\verify.ps1
```

More context: `README.md` (overview), `docs/design.md` (architecture, W3C results, benchmarks), `docs/xml-parser-plan.md` (research and decisions), `AGENTS.md` (repository agent guide).
