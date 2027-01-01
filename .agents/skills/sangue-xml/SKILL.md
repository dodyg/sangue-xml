---
name: sangue-xml
description: Parse, inspect, validate, and write XML 1.0 documents in Blood with the pure-Blood sangue-xml library (non-validating XML 1.0 Fifth Edition + Namespaces 1.0, internal DTD subset, entities, read-only Document tree, writer, and CLI). Use when a Blood task needs XML parsing or writing, namespace-aware navigation, well-formedness diagnostics, DTD/entity behavior, or when adding sangue_xml as a dependency.
---

# sangue-xml

Use `sangue_xml` (namespace `sangue.xml`) to read, inspect, validate, and write XML in Blood. It is pure Blood: `caps: []`, no FFI, no I/O, no external dependencies.

**Conformance scope:** non-validating XML 1.0 (Fifth Edition) + Namespaces in XML 1.0. It checks well-formedness, processes the internal DTD subset (internal entities, parameter entities at declaration boundaries, default attributes, attribute-value normalization), resolves namespaces, and reports positioned `Error` values. It does not validate against DTD content models, support XML 1.1/XSD/XPath/C14N, or fetch external entities/DTDs.

## Add the dependency

Local checkout:

```blood
Package {
    name: "my-app"
    deps: [
        Dep { name: "sangue_xml", source: .Path { path: "../sangue-xml" } }
    ]
}
```

Tagged release:

```powershell
blood pkg add github:dodyg/sangue-xml@v0.1.0 --name sangue_xml
```

Keep `caps` off the library. Only a program/CLI `main` that reads files or stdio needs `.Fs` / `.Stdio` (and `.Env` for `std.os.args()`).

## Quick recipes

### Parse and read

```blood
fn title_of(input: str) -> str fails { sangue.xml.Error } {
    let doc = sangue.xml.parse(input)?
    let .Some(root) = doc.root() else { return "" }
    let name: sangue.xml.QName = doc.name(root)   // local, prefix, uri
    let id: str = doc.attr(root, "id") ?? ""
    for child in doc.children(root) {
        if doc.kind(child) is .Element && doc.local_name(child) == "title" {
            return doc.text(child)
        }
    }
    "no title for ${name.local} (${id})"
}
```

- `parse(src)` takes UTF-8 text; `parse_bytes(bytes)` handles files/network/stdin. Byte parsing detects UTF-8, UTF-16 LE/BE (with or without BOM), US-ASCII, and ISO-8859-1, strips a BOM, and normalizes CRLF/CR to LF.
- `parse_with(src, sangue.xml.Options { ... })` and `parse_bytes_with` set limits or `.Forbid` external references.
- `Document` is immutable; `NodeId` handles stay valid for the document's lifetime.

### Navigate a document

```blood
let doc = sangue.xml.parse(input)?
let .Some(root) = doc.root() else { return }

let qn: sangue.xml.QName = doc.name(root)       // { local, prefix, uri }
let kind: sangue.xml.NodeKind = doc.kind(root)  // .Element, .Text, .Comment, .Pi, .SkippedEntity

let href: Option<str> = doc.attr(root, "href")          // first local-name match, any namespace
let xlink: Option<str> = doc.attr_ns(root, "http://www.w3.org/1999/xlink", "href")

for child in doc.children(root) {
    if doc.kind(child) is .Text {
        let data: str = doc.value(child)     // decoded character data
    }
}
let pos: sangue.xml.Position = doc.position(root)       // { offset, line, column }
```

Namespace declarations (`xmlns`, `xmlns:*`) are resolved into names and are not attributes. Unprefixed attributes have `uri == ""`; the `xml` prefix is always bound to `http://www.w3.org/XML/1998/namespace`. Whitespace-only text is preserved, CDATA becomes a `Text` node, comments and PIs are nodes, and an unread external entity under the default policy is a `SkippedEntity` node (its name is `local_name(id)` / `value(id)`).

### Handle errors

```blood
try {
    let doc = sangue.xml.parse(input)?
    sangue.xml.write(doc)
} catch {
    e => "line ${e.line}, column ${e.column}: ${e.message}"
}
```

`Error { code, offset, line, column, message }` implements `std.Show`. `offset` is the normalized UTF-8 byte offset; `line` and `column` are 1-based (scalar columns). Common codes: `.MismatchedTag`, `.DuplicateAttribute`, `.DuplicateExpandedAttribute`, `.UndeclaredEntity`, `.RecursiveEntity`, `.InvalidNamespace`, `.UndeclaredPrefix`, `.MalformedDtd`, `.LimitExceeded { limit }`, `.EntityBudgetExceeded`, `.ExternalEntityForbidden`. Hostile input fails with `Error`, never a trap.

### Write

```blood
let out: str = sangue.xml.write(doc)                   // no XML declaration
let decl: str = sangue.xml.write_with(doc, sangue.xml.WriteOptions { declaration: true })
```

The writer emits well-formed XML with escaping and generated namespace declarations. It is **not** canonical XML (C14N). It preserves comments and PIs, expands internal entities, turns CDATA into escaped text, re-emits `SkippedEntity` nodes as `&name;`, and does not emit the original DOCTYPE or entity declarations.

### Options and limits

```blood
let opts: sangue.xml.Options = sangue.xml.Options {
    max_depth: 64u32
    external_entities: .Forbid
}
let doc = sangue.xml.parse_with(input, opts)?
```

Defaults (all `u32`, struct is `Copy`): `max_input_bytes` 256 MiB, `max_depth` 1024, `max_nodes` 1,000,000, `max_attributes_per_element` 1024, `max_name_bytes` 8 KiB, `max_token_bytes` 16 MiB, `max_entity_depth` 32, `max_entity_declarations` 4096, `entity_activation_bytes` 8 MiB, `entity_max_amplification` 100, `max_entity_expansion_bytes` 64 MiB, `external_entities` `.Notify` (never fetched; reported as `SkippedEntity`) or `.Forbid`.

## CLI

Build from the library repository: `blood build sangue.xml.cli.main -o .\sangue-xml.exe`

- `sangue-xml check [PATH]` — parses and prints `ok <nodes> <elements> <attributes>`; exit 1 with `line:col: error: message` on invalid input (stdin bytes when PATH is omitted).
- `sangue-xml format [PATH]` — parses and writes with an XML declaration.
- `sangue-xml bench <PATH> <ITERATIONS>` — prints `parse_ns=... write_ns=... nodes=... bytes=...`.
- Exit codes: 0 success, 1 invalid/I-O, 2 usage.

## Do / don't

- Do keep the library at `caps: []`; no I/O, FFI, or new dependencies.
- Do use `parse_bytes` for arbitrary bytes and handle `Error` with `?` or `try/catch`.
- Do use `attr_ns` when a local name may exist in several namespaces.
- Don't expect DTD validity checking, XML 1.1, XSD/XPath/XInclude/C14N, or external entity/DTD loading.
- Don't rely on `write` for source-preserving round trips (DOCTYPE/entity declarations/CDATA are not preserved).
- Don't put colons in PI targets, entity names, or notation names; namespace-aware parsing rejects them. Prefixed element/attribute names and DTD declaration names are fine.
- Don't add `try` fallbacks that swallow parse errors; let `Error` propagate or report its `line`, `column`, and `code`.

## Working in the sangue-xml repository

From the repo root with Blood 0.0.29:

```powershell
blood check
blood lint
blood test
blood build sangue.xml.cli.main -o .\sangue-xml.exe
pwsh -File scripts\verify.ps1   # adds W3C suite and benchmark when paths exist
```

For the W3C suite, download `xmlts20130923.tar.gz` outside the repo (default `%TEMP%\xml-reference\xmlconf`) and run `pwsh -File scripts\run-w3c-suite.ps1 -Exe .\sangue-xml.exe -SuiteDir <xmlconf>`.

See `references/api.md` for the complete API, options, and error codes; `docs/design.md` for architecture, W3C results, and benchmarks; `README.md` for the user-facing overview.
