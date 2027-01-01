# sangue-xml — XML 1.0 parser plan

Implemented on branch `feat/xml-parser` (2026-12-28). This document records the research, design decisions, and implementation plan for a spec-compliant XML parser written in [Blood](https://github.com/anomalyco/blood). See [workspace.blood](../workspace.blood) for the current compiler version and [design.md](design.md) for conformance and benchmark results.

## 1. Goal and scope

Build `sangue_xml` (namespace `sangue.xml`): a pure-Blood XML parser with `caps: []`, no FFI, no external packages, and no I/O, plus a separate CLI/example workspace member and a friendly README/AGENTS guide — following the conventions of the sibling [sangue-kdl](../../sangue-kdl) library.

**Conformance target for v1: a non-validating XML 1.0 processor.**

- W3C XML 1.0 (Fifth Edition), including the internal DTD subset obligations of a non-validating processor (XML 1.0 §5.1).
- Namespaces in XML 1.0 (Third Edition).
- Full well-formedness checking; clear, typed, positioned errors on every well-formedness violation.
- No DTD validity checking (XML 1.0 §5.1 "validating processor") in v1 — designed as an opt-in layer later.
- XML 1.1, XSD, XPath, XInclude, and canonical XML (C14N) are out of scope.

"Spec compliant" has a precise meaning here. XML 1.0 §5.1 says:

> Non-validating processors are REQUIRED to check only the document entity, including the entire internal DTD subset, for well-formedness. … they are REQUIRED to process all the declarations they read in the internal DTD subset and in any parameter entity that they read … MUST use the information in those declarations to normalize attribute values, include the replacement text of internal entities, and supply default attribute values.

So a parser that only tokenizes tags and rejects unknown `&name;` is **not** XML 1.0 compliant for documents with a DOCTYPE. The plan includes the internal DTD subset, internal entity expansion, default attributes, and attribute-value normalization, while refusing all external retrieval by default (see §6).

## 2. What the W3C spec requires (compliance inventory)

| Area | Spec anchors | What the implementation must do |
|---|---|---|
| Characters | §2.2 production `[2] Char` | Accept only `#x9`, `#xA`, `#xD`, `[#x20-#xD7FF]`, `[#xE000-#xFFFD]`, `[#x10000-#x10FFFF]`; reject NUL, C0 controls (except TAB/LF/CR), surrogates, `U+FFFE`/`U+FFFF`. Check on every input path (UTF-8, UTF-16, refs). |
| Names | `[4]` `[5]` `NameStartChar`/`NameChar` | Implement the exact 5th-edition ranges (including `#x10000-#xEFFFF` start, `-`, `.`, `#xB7`, combining marks, `#x203F-#x2040`), not an ASCII shorthand. Namespaces require `NCName`/`QName` rules on top. |
| Encoding | §4.3.3, Appendix F | Detection with and without BOM per Appendix F. Must support UTF-8 and UTF-16; plan also supports US-ASCII and ISO-8859-1. Declared-but-unsupported encoding is a fatal error. Strip BOM. |
| End-of-line | §2.11 | Normalize `#xD#xA` and lone `#xD` to `#xA` before any other processing; offsets/lines reported against the normalized document. |
| Prolog/document | `[1]`–`[28]` | Optional XML declaration (only at start, exact syntax), `Misc*`, optional `DOCTYPE`, one root element, `Misc*`; reject text/PI/declaration in wrong places. Version `1.x` other than `1.0` is processed as XML 1.0 per the §2.8 note. |
| Elements/tags | §3.1 `[39]`–`[44]` | `<`, `</`, `/>` grammar, `S` before attributes, quote rules, no `<` in values; start/end tag **qualified names must match exactly**, prefix included; no duplicate attributes. |
| Comments | `[15]` | No `--` inside, no trailing `-`; positions preserved. |
| PIs | `[16]`/`[17]` | Target is a `Name`; target `xml` (case-insensitive) is reserved; data to `?>`. |
| CDATA | `[18]`–`[21]` | Literal content, not entity-decoded; `]]>` must terminate it; `]]>` is illegal in ordinary content. |
| References | `[66]`–`[68]`, §4.1 | Decimal `&#...;` and lowercase-hex `&#x...;` character references validated against `Char`; predefined `lt amp gt apos quot`; entity references resolved from declarations. Invalid refs are well-formedness errors (the existing Blood `xml` scanner deliberately leaves them literal — the parser cannot). |
| Attributes | §3.3.3 | Normalize all attribute values: character refs appended verbatim; entity refs expanded recursively; whitespace `#x9/#xA/#xD` → space; then for non-CDATA declared types trim and collapse spaces. Also supply `ATTLIST` default attributes. |
| Entities | §4.2–§4.6 | Internal general entities, internal parameter entities in the DTD, unparsed/external declarations recorded, no recursion, entity replacement parsed as markup where it applies (an entity may contain balanced elements), WFC "No `<` in Attribute Values", "No External Entity References" in attribute values, "Entity Declared", "No Recursion", "Parsed Entity". |
| DTD internal subset | `[28]`–`[29]`, §3.2–§3.4 | Parse `ELEMENT`, `ATTLIST`, `ENTITY`, `NOTATION`, comments, PIs, parameter-entity references. Enforce `Proper Declaration/PE Nesting` and `PEs in Internal Subset` WFCs. Conditional sections are external-subset only. |
| Namespaces 1.0 | Namespaces in XML 1.0 | QName syntax, prefix scope stack, default namespace applies to elements only (never attributes), `xmlns=""` unbinds default, `xmlns:p=""` is **not** allowed in NS 1.0, `xml` and `xmlns` prefixes reserved, unprefixed attributes have no namespace, duplicate attributes are detected by **expanded name** (namespace URI + local name), not just prefix string. |
| Non-validating processor | §5.1 | Process all declarations in the internal subset and in read parameter entities up to the first unread parameter entity; if an unread parameter entity reference is followed by declarations, ignore them unless `standalone="yes"`. Read no external subset/entities. |

Also required in spirit by §4.4.3: when a non-validating processor recognizes but does not read an external parsed entity, it **must inform the application**. That becomes an explicit `SkippedEntity` event / unresolved entity node, not silent data loss.

## 3. Research: approaches and prior art

### 3.1 Streaming / pull parsers

- **Expat** (C, pull/push SAX): tiny, fast, battle-tested, XML 1.0 + partial 1.1. Entity expansion was a long CVE history (billion laughs); modern Expat exposes explicit amplification-ratio and activation-threshold guards (`XML_SetBillionLaughsAttackProtectionMaximumAmplification`, added 2.4.0, extended 2.7.2) instead of banning DTDs.
- **.NET `XmlReader`** (pull): default `DtdProcessing` is `Prohibit` in modern .NET; resolver is off on .NET Core. `XmlValidatingReader`/`XmlReaderSettings.ValidationType` adds DTD/XSD validation at extra cost. Allocating, `string`-centric API; that is exactly what XmlEssentials set out to replace.
- **quick-xml** (Rust): "almost zero-copy" pull reader/writer using `Cow`, buffer reuse, optional `encoding` and namespace-resolution features. Non-validating; DTD is an event, not a processor. Excellent performance/DX data point: spans/borrowed events and caller-reused buffers.
- **Go `encoding/xml`**: streaming token decoder plus struct unmarshalling; not a conformance parser (no DTD processing, user-supplied `Decoder.Entity` map, namespace handling through `Space` attribute). Good DX for simple cases, weak compliance.
- **Blood `xml` package** (already shipped with the compiler, `caps: []`): a bounded incremental XML 1.0 **token scanner** with span-based tokens (`Text`, `StartTag`, `EndTag`, `EmptyTag`, `Comment`, `Cdata`, `Pi`, `Declaration`), attributes with raw/decoded spans, predefined + numeric entity decoding, escaping helpers, and chunk-resumable scanning. Defaults: 16 MiB pending token, 65,536 attributes per tag, effective 32 MiB buffer, duplicate qualified attributes rejected. It explicitly leaves to consumers: tree building, start/end tag matching, namespace resolution, single-root checking, DTD/entity declarations, §2.11 EOL normalization, §3.3.3 attribute whitespace normalization, and BOM stripping. Unknown entities stay literal, and it has no writer beyond two escapers. Useful proven design and a potential baseline, but not a spec parser.

**Takeaway:** pull/event design is the right core for performance, memory control, and bounded security; but a lexer alone is not compliance. The entity/DTD/namespace semantics must live in a layer that can re-enter the scanner with entity replacement text.

### 3.2 Read-only tree / DOM

- **roxmltree** (Rust): read-only tree, zero dependencies, no `unsafe`, lxml-like behavior, preserves node/attribute positions, resolves element and attribute namespaces, attribute-value normalization, entity/character references, comments/PIs, UTF-8 BOM; **no** non-UTF-8 input, no complete DTD, no modification/writing. Its README reports `huge_roxmltree` 2.99 ms vs `huge_libxml2` 6.85 ms on its huge benchmark. Shows the value of an immutable, position-preserving, compact tree for DX + speed.
- **pugixml / tinyxml2** (C++): small, very fast DOM; limited DTD/namespace rigor; good examples of minimal node layouts.
- **XDocument / XmlDocument** (.NET): convenient LINQ/axis querying, mutable, allocation-heavy, depends on BCL XML stack.
- **Blood `yaml` package** (local precedent): flat 16-byte preorder **tape** (`Doc`) instead of per-node objects, side indexes for anchors/tags, borrowed-source view parsing plus owned parsing, reusable `ParseScratch`, SIMD scanning, `Options` limits, positioned `Error` (`line`, `col`, `offset`, `msg`), and official-suite conformance work. This is the best local template for our `Document`.

**Takeaway:** a compact flat-tape read-only DOM on top of the event parser gives the best Blood DX/performance tradeoff; positions (offset/line/column) should be preserved per node.

### 3.3 Full validating processors

- **libxml2** (C): the reference-scale implementation (DTD + XSD validation, HTML, XPath, writers, encodings). Its security depends on flag discipline (`XML_PARSE_NONET`, no `NOENT`/`HUGE` on untrusted input) and on staying current with entity-expansion CVEs (e.g. CVE-2013-0338, CVE-2014-3660). Huge codebase.
- **Xerces (Java/C++) / Saxon**: complete XML/XSD stack, large runtimes.

**Takeaway:** full validation + every encoding is enormous scope. For a first Blood library, matching the non-validating conformance class and keeping validation as a later opt-in layer is the right compliance/security/performance balance.

### 3.4 Typed / serializer-first stacks — XmlEssentials (C#)

[CloudNimble/XmlEssentials](https://github.com/CloudNimble/XmlEssentials) is a detailed, STJ-shaped XML stack spec (reader, writer, immutable/mutable DOM, converters, source-generated POCO mapping). Key facts from its spec:

- **Layering:** `Utf8XmlReader` (`ref struct`, resumable, `IsFinalBlock`/`NeedMore`) → `Utf8XmlWriter` (`IBufferWriter<byte>`) → immutable `XmlDocument`/`XmlElement` (ArrayPool) and mutable `XmlNode` → `XmlSerializer` + source-generated `XmlTypeInfo<T>`. Zero dependency on `System.Xml.*`.
- **XML subset:** well-formed UTF-8 XML **1.0 and 1.1** with namespaces, comments, CDATA, PIs, `xsi:nil`. One tokenizer, a `Version` flag chosen from the declaration (or writer option); it explicitly handles 1.0 vs 1.1 line endings, `RestrictedChar`, and NS 1.1 prefix undeclaration. **No DTD at all** — `<!DOCTYPE` is a hard error (XMLESS8000) "XXE mitigation"; only the five predefined entities exist, so billion laughs is structurally impossible.
- **Security model:** `MaxDepth` default 64; `MaxAttributeCount` (including `xmlns*`), `MaxNameByteCount`, `MaxTextByteCount`, `MaxCommentByteCount`, `MaxDocumentByteCount` (0 = unbounded by caller's choice, enforced *while* buffering); no schema fetching; attribute duplicate checking and namespace work audited and fixed to be **linear time** (hash tables keyed by local name alone + unseeded FNV was quadratic; per-pair namespace-name comparisons were expensive). This "algorithmic complexity" section is directly relevant: size limits alone do not prevent per-byte quadratic work.
- **Fidelity rules worth copying:** an end tag's **prefix is significant** (start/end match is the full QName; namespace equality is only for infoset names); incomplete-token errors are deferred until the token can be completed (`NeedMore` first, then Malformed).
- **Not directly applicable:** C#-specific spans/`IBufferWriter`/AOT/trimming/source generators; **and rejecting DTDs means it is not XML 1.0 compliant for DTD-bearing documents** (it chose a safe subset). Blood has no runtime reflection, so a serializer-first design would need a separate codegen story; that belongs to a future layer, not the parser.

**Takeaway:** borrow the layer cake, the limit-preset thinking, the linear-time namespace/attribute checks, the `NeedMore` chunk-boundary semantics, and the "one tokenizer, version flag" architecture. Keep the DTD internal subset (spec compliance) but make it safe with hard entity budgets; keep XML 1.1 out of v1 but leave the version flag in place.

### 3.5 Reusing or wrapping

- **Depend on the Blood `xml` scanner package:** attractive in theory, but on this Windows host `blood pkg lock`/`pkg add` fails for any package with `git ... unable to access 'NUL'`; and the scanner deliberately omits most spec-level work (EOL/BOM, tag matching, namespaces, DTD, strict entity errors). Building `sangue_xml` as its dependency would still leave 80% of the parser to write plus a coupled token API to work around. Decision: **own the scanner** in `sangue-xml`, borrow its proven design (span tokens, incremental resumable state, bounded buffers, SIMD-friendly scanning), and keep the library zero-dependency like `sangue-kdl`. If the scanner dependency becomes desirable later, our token types are separate.
- **FFI to libxml2/expat:** breaks the pure-Blood, `caps: []`, zero-dependency identity of the repo, adds native build/link/ship problems on Windows, and imports a CVE-prone surface. Rejected.
- **Parser generator / PEG / combinators:** XML grammar plus contextual DTD/entity semantics is a poor fit; generated parsers hurt error quality, streaming, and allocation control. Rejected.
- **Rust/Python/JS reference parsers (porting):** useful as test oracles only (differential dev tests), not as dependencies.

## 4. Decision: one layered pure-Blood engine

Chosen architecture (weighted matrix below):

```mermaid
flowchart TB
  bytes["Input: str / [u8] chunks"] --> decode["decode: encoding detect, BOM, EOL normalize (XML 1.0 §2.11)"]
  decode --> scan["scan: characters → tokens with byte spans + positions"]
  scan --> parse["parse: document grammar, namespaces, DTD internal subset, entities, attribute normalization"]
  parse --> events["Events (pull, split-able: Token / NeedMore / Eof)"]
  events --> doc["Document: read-only flat tape DOM (typed nodes, attrs, string pool, positions)"]
  events --> stream["Reader: span-based events for large/chunked input"]
  doc --> write["write: serializer + escaping (not C14N)"]
  parse --> err["Error { code, offset, line, column, message }"]
```

**Balance of the four axes**

| Criterion | Weight | Why this design |
|---|---|---|
| Compliance | 35% | Full XML 1.0 non-validating obligations: internal DTD subset, entities, attribute normalization/defaults, exact Char/Name ranges, namespaces 1.0, Appendix F encoding detect, EOL rules. No hidden subsetting like DTD-as-error. |
| Security | 30% | No I/O by construction (`caps: []`); external entities are never fetched; internal entity expansion has amplification + absolute budgets; explicit configurable structural limits; linear-time namespace/duplicate checks; no recursion on untrusted nesting (explicit stacks); all errors are typed values, never traps. |
| Performance | 20% | Single pass over bytes, zero-copy spans, ASCII/SIMD fast paths, one flat tape DOM with reusable scratch, pull events avoid DOM entirely for large documents, entity frames only when used. |
| DX | 15% | One-call `parse`/`parse_bytes` → easy immutable `Document`; positioned typed errors with `Show`; a `Reader` for streaming; a `Writer`; a small CLI (`check`, `format`, `events`, `bench`). Mirrors `sangue-kdl`'s API feel and repo layout. |

**Weighted alternatives**

| Option | Compliance | Security | Performance | DX | Fit for this repo |
|---|---:|---:|---:|---:|---|
| **Layered engine (chosen)** | 5 | 5 | 4 | 5 | Pure Blood, zero deps, streaming + DOM + writer |
| Single-pass scannerless recursive descent only | 4 | 5 | 4 | 4 | Viable (KDL variant A style) but awkward for entity→markup re-entry and chunked input |
| Depend on Blood `xml` scanner + spec layer | 4 | 4 | 4 | 4 | Dependency tooling broken here; scanner covers only lexical subset |
| FFI libxml2/expat | 5 | 3 | 3 | 2 | Breaks pure-Blood, FFI caps, platform/CVE burden |
| XmlEssentials-style typed-first (no DTD) | 3 | 5 | 4 | 5 (for .NET) | Not XML 1.0 conformant for DTD documents; needs codegen in Blood |
| Parser generator | 2 | 3 | 2 | 2 | Poor fit for entity re-entry, diagnostics, limits |

Note: a two-variant implementation swarm (like `sangue-kdl`) is optional. If used, Variant A is a single-pass scannerless parser and Variant B is the explicit scanner + event parser below; select on W3C conformance first, then benchmarks. The entity-frame requirement makes the scanner core the safer base either way.

### Module layout (mirrors `sangue-kdl`)

```text
sangue-xml/
  package.blood         name "sangue_xml", version "0.1.0", src ".", caps: []
  workspace.blood       members: [".", "cli", "examples"]
  blood-lint.json       {"lexicon": true}
  xml.blood             public entry points: parse, parse_bytes, write, …
  options.blood         Options, Limits, ExternalEntities, WriteOptions
  error.blood           Error, ErrorCode, Position, std.Show
  decode.blood          encoding detection (Appendix F), UTF-8/16/ASCII/8859-1, BOM, EOL
  scan.blood            tokenizer: XML 1.0 Char/Name checks, spans, incremental state
  ns.blood              namespace scopes, prefix→URI binding stack, expanded names
  entities.blood        reference validation/decoding, expansion stack, budgets
  dtd.blood             internal subset grammar + declaration tables (ELEMENT/ATTLIST/ENTITY/NOTATION)
  parse.blood           document grammar, start/end matching, normalization, events
  doc.blood             Document flat tape + navigation (NodeId, QName, Attr, Position)
  write.blood           serializer + escaping
  *_tests.blood         unit, suite helper, attack corpus, property tests
  cli/                  package sangue_xml.cli; main.blood
  examples/             package sangue_xml.examples; main.blood
  scripts/              run-w3c-suite.ps1, verify.ps1
  docs/xml-parser-plan.md (this file), docs/design.md (after implementation)
```

## 5. Compliance design details

### 5.1 Decode layer

- Detect encoding per Appendix F: BOMs (`EF BB BF` UTF-8, `FE FF` UTF-16BE, `FF FE` UTF-16LE) and BOM-less patterns (`00 00 00 3C`… UTF-32; `3C 00 3F 00` UTF-16LE; `00 3C 00 3F` UTF-16BE; otherwise ASCII-compatible). UTF-32 is detected and reported as unsupported in v1.
- Decode to Unicode scalars internally; the normalized text remains UTF-8 in a contiguous buffer (Blood `str` is UTF-8). UTF-8 input fast path validates and normalizes in place when possible; UTF-16 transcodes into the buffer.
- XML declaration `version`, `encoding`, `standalone`: validate syntax, require UTF-8/16/ASCII/ISO-8859-1 for declared encodings (matching the actual encoding per spec rules), process `1.x` as 1.0 per the §2.8 note. Note `<?xml` with no space before `?>`/attributes is not an XML declaration and is an error.
- EOL normalization and BOM stripping happen before tokenization; line/column tracking uses normalized EOLs. Offsets are byte offsets **into the original input**; mapping normalized positions back across UTF-16/CRLF is documented (the `Position` type should carry the original byte offset and normalized line/column).

### 5.2 Scanner and parser

- Scanner emits spans, not strings. Token kinds: `Text`, `StartTag`, `EndTag`, `EmptyTag`, `Comment`, `CData`, `Pi`, `XmlDecl`, `Doctype`, plus internal markers for DTD punctuation. Attribute spans keep quote byte and raw value range.
- The parser consumes tokens with an explicit element stack (`Vec<u64>` spans + name ids + ns scope marks), never recursive descent over input depth.
- **Entity input frames:** general entity references expand by pushing a frame onto an input-cursor stack (document frame at the bottom; entity frames hold replacement text + reference-site position + budget accounting). Markup produced by an entity is parsed in place, so nested/balanced markup in entities works and WFC "Parsed Entity" is enforced (an entity's replacement must be properly nested; constructs cannot begin in one entity and end in another, §4.3.2). Errors inside entity text report the reference site plus the entity name in `message`.
- Namespace scopes: one persistent binding table (`std.SecureMap` keyed by prefix → stack of binding entries) pushed/popped per element, so prefix resolution is O(1) rather than walking the element stack; namespace URIs get integer ids per binding so attribute duplicate checks hash `(uri_id, local_name)` with the seeded map. Attribute iteration for the user can stay linear (typical 2–10 attributes); only duplicate detection uses the hash index when attribute count exceeds a small threshold (e.g. 16), capping work at `max_attributes`.
- Attribute normalization (§3.3.3) is implemented during tag parsing, using the DTD attribute type table for non-CDATA collapsing, and supplying defaults for declared attributes that are absent. External entity refs in attribute values are fatal; internal entity refs are expanded recursively with whitespace replacement and never treated as markup.
- The parser builds the external-subset-relevant state only from the internal subset. If a parameter entity is referenced but not read (all external PEs in v1), processing of later declarations follows §5.1 (ignored unless `standalone="yes"`).
- XML 1.0 `standalone` contributes to the "Entity Declared" WFC nuance and default-attribute semantics; handle per §5.1/§4.1 and cover with tests.

### 5.3 Well-formedness error taxonomy

`Error` is a value with `code`, `offset`, `line`, `column`, `message`; `ErrorCode` is a closed enum (like KDL's `ErrorKind`) with families:

- Input: `InvalidUtf8`, `InvalidUtf16`, `UnsupportedEncoding`, `InvalidChar`, `InvalidBom`, `InvalidDecl`, `VersionNotSupported` (for non-`1.x` versions).
- Grammar: `InvalidName`, `MalformedTag`, `MalformedAttribute`, `MissingAttributeValue`, `MalformedComment`, `MalformedPi`, `MalformedCdata`, `CdataEndInContent`, `MalformedReference`, `MalformedDoctype`, `MalformedDtd`, `InvalidReference`.
- Structure: `MismatchedTag`, `NoRootElement`, `MultipleRootElements`, `ContentAfterRoot`, `ExternalEntityInAttribute`, `UndeclaredEntity`, `UnparsedEntityReference`, `RecursiveEntity`, `DuplicateAttribute`, `DuplicateExpandedAttribute`, `UndeclaredPrefix`, `IllegalPrefix`, `InvalidNamespaceDeclaration`, `ReservedNamespaceUri`.
- Limits: `LimitExceeded { limit: LimitKind }` (depth, attributes, nodes, name/text/token bytes, input bytes), `EntityBudgetExceeded`, `TooManyEntityExpansions`.
- State/usage: `WrongState` (push after error/finish, misuse), `Unsupported`.

Every violation returns `fails { Error }`; the parser never traps on input. `std.Show` renders `"line L, column C: message"` and interpolation `"$e"` works. Messages are bounded (no giant name/value echoes).

### 5.4 Explicitly out of scope for v1

- Validating mode (DTD validity constraints: element content models, ID/IDREF, attribute enumeration constraints, ENTITY/ENTITIES notation checks, standalone VC). Architected as a later layer over the parsed DTD tables (§10).
- XML 1.1 (line ends NEL/LS, RestrictedChar, NS 1.1 undeclaration). The tokenizer keeps a `Version` field so support can be added without a second parser.
- XSD/XPath/XInclude/C14N; external entity or external DTD retrieval (caller-supplied in-memory resolver is a future option); legacy non-ASCII encodings (Shift_JIS/EUC-JP/ISO-2022-JP/windows-125x) — listed with the affected W3C suite cases in the runner output. UTF-8, UTF-16, US-ASCII, ISO-8859-1 are in scope.

## 6. Security model

| Threat | Mitigation (default) |
|---|---|
| XXE / external entity / external DTD (CWE-611) | Library has `caps: []` and performs no I/O. External entities are never fetched. Default `ExternalEntities.Notify`: reference is recognized, not read, and reported as a `SkippedEntity` event / unresolved entity node (XML 1.0 §4.4.3 requires informing the application). `.Forbid` turns any external reference into an error. External entity references in attribute values are always fatal (§4.4.4). |
| Billion laughs / entity expansion (CWE-776, CWE-400) | Entity expansion uses an accounting budget: activation threshold (8 MiB expanded), maximum amplification ratio (100×) and a hard absolute expanded-byte cap (64 MiB); `max_entity_depth = 32`; recursion detected by an active-entity stack (WFC No Recursion). Exceeding any budget is a normal `Error`, checked while expanding. No external entities are expanded at all. |
| Quadratic blowup | No backtracking; entity expansion is frame-based and budgeted; namespace lookup via persistent prefix map; attribute duplicate detection via hash of `(uri_id, local)` above a small-count threshold; duplicate DTD declarations of entities/attributes keyed in seeded maps. Work per input byte is bounded by a constant. |
| Deep nesting / stack overflow | Explicit element stack (heap `Vec`), `max_depth = 1024`; DTD and entity nesting separately bounded; native recursion is not driven by input. |
| Wide attributes / huge names / giant text tokens | `max_attributes_per_element = 1024`, `max_name_bytes = 8 KiB`, `max_token_bytes = 16 MiB` (text run, comment, PI, CDATA, attribute value, declaration), all configurable. |
| Memory exhaustion in `Document` | `max_nodes = 1_000_000`, single allocation-controlled tape; `parse` over a slice also checks `max_input_bytes = 256 MiB`; `parse` fails cleanly instead of growing unbounded. |
| HashDoS | Unseeded `Map`/`Set` are not used for untrusted keys: namespace prefixes, entity names, DTD attribute tables use `std.SecureMap` (per Blood guidance). |
| Silent data loss | Unresolved external entities remain visible as events/nodes and writer output preserves `&name;`; errors never truncate silently. |
| Panic/trap on hostile bytes | All indexing bounds-checked; invalid input always becomes `Error`; fuzz/property tests and an attack corpus as gates. |

Defaults are a deliberate balance: generous enough for real-world OOXML/SVG/RSS documents (which are usually shallow, a few attributes, UTF-8), strict enough to stop classic attacks. Every limit is in `Options`, and the docs list what a caller gives up when raising each one.

## 7. Performance plan

- **One pass, zero-copy spans.** Scan normalized bytes; tokens/attributes are offsets into the retained buffer. No string allocation for tag names until a decoded name is requested (DOM pools/copies only what it stores).
- **Fast paths.** ASCII SIMD scan for `& < > ] / " '` and whitespace (`std.simd.u8x32` on x86-64-v3, scalar fallback), similar to Blood `yaml`/`xml` scanners. `str` input skips UTF-8 validation but still checks XML `Char` and finds markup bytes with the same SIMD loop. Skip UTF-16 decode paths when not needed.
- **Flat tape `Document`.** Preorder node array + attribute side array + string pool (short `str` values are inline in Blood, up to 23 bytes, so many names/values cost no heap). Node ids are `u32` indices; navigation is integer arithmetic. Measured type sizes recorded in `docs/design.md`.
- **Reusable scratch.** `ParseScratch` (element stack, ns map, attr hash, entity tables) can be reused via `parse_into`-style entry points, matching `yaml`'s `ParseScratch`.
- **Pull events avoid the tree.** Large documents can stream through `Reader` with bounded memory; entity frames only exist when the document uses entities; DTD tables only when a DOCTYPE is present.
- **Benchmarks and gates.**
  - `blood bench` microbenchmarks (`bench_*` public functions): tiny doc, attribute-heavy, namespace-heavy, text-heavy, comments/PIs/CDATA, entity-normalization, error paths.
  - CLI `sangue-xml bench <PATH> <ITERATIONS>` printing `parse_ns`, `write_ns`, `nodes`, `bytes` (same shape as `sangue-kdl`).
  - Workloads: a small RSS feed, an SVG, a generated OOXML-like sheet, a large escaped-text document, a deep/wide stress set, and a UTF-16 fixture; record ns/MB and peak memory in `docs/design.md`.
  - `blood profile --alloc` / `--heap-live` to confirm hot paths allocate only `Document`'s tapes/pool; `@budget(max_heap_allocs: 0)` test wrappers on scanner/event hot helpers.
  - Performance targets are set from the first measured baseline; do not optimize before measuring, revert any change that regresses `--compare`.

## 8. DX: API, CLI, docs

All public items live in namespace `sangue.xml`. One-call API first (like `sangue-kdl` and `yaml`):

```blood
pub fn parse(src: str) -> Document fails { Error }
pub fn parse_bytes(bytes: [u8]) -> Document fails { Error }
pub fn parse_with(src: str, options: Options) -> Document fails { Error }
pub fn parse_bytes_with(bytes: [u8], options: Options) -> Document fails { Error }
pub fn write(doc: Document) -> str
pub fn write_with(doc: Document, options: WriteOptions) -> str
```

```blood
let doc = sangue.xml.parse(src)?
let .Some(root) = doc.root() else { return }
let title = doc.attr(root, "id") ?? ""
for i in 0..doc.child_count(root) {
    if doc.child_at(root, i) is .Some(child) {
        let name = doc.name(child)      // QName { prefix, local, uri }
        let text = doc.text(child)      // direct text children, decoded
    }
}
```

`Document` is an immutable read-only tape:

- `root() -> Option<NodeId>`, `kind(id) -> NodeKind` (`Element`, `Text`, `Comment`, `Pi`, `UnresolvedEntity`).
- `name(id) -> QName` with `local`, `prefix`, `uri`; `attr(id, local) -> Option<str>` for no-namespace attributes and `attr_ns(id, uri, local)` for namespaced ones; `attr_count`, `attr_at(index) -> Attr`.
- `first_child`, `next_sibling`, `parent`, `child_count`, `child_at`, `children() -> Vec<NodeId>` (or an iterator-style walk), `text(id)`.
- `position(id) -> Position { offset, line, column }` preserved per node.
- `find(local) -> Vec<NodeId>` convenience; deeper querying is left to users (no XPath).
- `Namespace` declarations are resolved on names (elements/attributes) and not listed as ordinary attributes; the writer re-declares as needed. `unresolved_entities()`/nodes expose the skipped external references.
- `Document` keeps a copy of its source text (owned parse) so the tape is self-contained.

Low-level streaming API (proven pattern of Blood `xml.Scanner`): `Reader.new(options)`, `push(chunk)` / `finish()`, `next() -> Step` with `Step { Event { event }, NeedMore, Eof }`; events carry byte spans into `reader.buffer()` plus decoded values via a scratch accessor; document what invalidates spans (`push`). A slice reader convenience drives push+finish over one buffer. `Document.parse_bytes` is built on this engine, so the two cannot diverge.

`Writer`: `write(doc)` emits an XML declaration (optional via `WriteOptions`), elements/attributes with escaping (`& < >` in text; `& < >` and quote in attributes; CR/tab/LF handling), comments, PIs, CDATA, unresolved entity references; indentation is opt-in and never rewrites mixed-content whitespace. Named `write`, **not** "canonical" (C14N is a separate spec).

`Options` (defaults in parens):

| Field | Default | Notes |
|---|---:|---|
| `max_input_bytes` | `268_435_456` | 256 MiB; checked before/while consuming |
| `max_depth` | `1024` | element nesting |
| `max_nodes` | `1_000_000` | `Document` nodes |
| `max_attributes_per_element` | `1024` | includes `xmlns*` declarations |
| `max_name_bytes` | `8_192` | per name |
| `max_token_bytes` | `16_777_216` | text run, comment, PI, CDATA, attr value, declaration |
| `max_entity_depth` | `32` | nested entity frames |
| `max_entity_declarations` | `4_096` | internal subset |
| `entity_activation_bytes` | `8_388_608` | budgets active after this much expansion |
| `entity_max_amplification` | `100` | expanded/consumed ratio |
| `max_entity_expansion_bytes` | `67_108_864` | hard absolute cap |
| `external_entities` | `.Notify` | `.Notify` or `.Forbid`; never fetches |

CLI (`cli/` member, `sangue.xml.cli.main`, caps limited to Fs/Stdio/Env for `main`):

- `sangue-xml check [PATH]` → `ok <nodes> <elements> <attributes>` or `line:col: CODE: message` on stderr, exit 1; reads stdin bytes when PATH is omitted.
- `sangue-xml format [PATH]` → parse and write deterministic output (not C14N); exit 0/1.
- `sangue-xml events [PATH]` → print the event stream (`StartElement {ns}local`, text summary) for debugging.
- `sangue-xml bench <PATH> <ITERATIONS>` → `parse_ns=<u64> write_ns=<u64> nodes=<u64> bytes=<u64>` using `std.perf.now_ns()` and `std.u64.black_box`.
- Exit codes: 0 success, 1 invalid input/I-O, 2 usage.

Docs: `README.md` friendly quick start (add as dependency with `.Path`, parse/write/navigate/errors/limits/CLI); `AGENTS.md` short agent guide (packages, commands, gates, no external deps, caps rules); `docs/design.md` architecture, conformance results, benchmark tables, memory sizes, tradeoffs.

## 9. Conformance and testing plan

**Official W3C XML Conformance Test Suite** (`xmlts20130923`, downloaded locally to a temp folder; not copied into the repo):

- Core suite (`xmlconf/xmlconf.xml` plus sub-catalogs): **2,586 tests** — 1,252 `not-wf`, 766 `valid`, 188 `invalid`, 32 `error`.
- Namespaces 1.0 (`eduni/namespaces/1.0/rmt-ns10.xml`): **48 tests** — 21 `not-wf`, 7 `valid`, 17 `invalid`, 3 `error`.
- Runner rules for non-validating mode: `not-wf` must fail; `valid` must parse; `invalid` is reported separately (non-validating may accept; not part of the v1 gate); `error` either outcome. Name-based skip list for tests that require excluding external resources or use out-of-scope encodings (Japanese EUC-JP/ISO-2022-JP/Shift_JIS), each skip printed with its reason. Namespace 1.1 cases are skipped.

`scripts/run-w3c-suite.ps1 -Exe .\sangue-xml.exe [-SuiteDir <path>]`: discovers catalogs, expands catalog entity includes, classifies outcomes, prints per-suite pass/fail and diffs, exits non-zero on failure. Default suite path (`$env:TEMP\xml-reference\xmlconf`) matches the `sangue-kdl` script convention; `scripts/verify.ps1` runs `blood check`, `blood lint`, `blood test`, `blood build`, the suite when present, and the benchmark.

Blood test layers:

- Unit tests per spec production (`p[2]` Char, `p[4]` NameStartChar full ranges, EOL, comment `--`, PI `xml`, CDATA `]]>`, refs, tags, NS edge cases) with exact `ErrorCode`/position assertions.
- DTD tests: internal entities, entity markup re-entry, recursion, redeclared predefined entities, attribute defaults, non-CDATA normalization, parameter-entity WFCs, `standalone`, unread external PE rule, external entity notify events.
- Chunk-invariance tests: every split point of a corpus produces the same result/error as one-shot parsing (resumable state).
- Encoding fixtures: UTF-8 ± BOM, UTF-16LE/BE with and without BOM, US-ASCII, ISO-8859-1, unsupported declared encoding, mismatched declaration.
- Round-trip: `parse(write(doc))` infoset-equivalent; write escaping tests.
- Attack corpus: billion laughs variants, quadratic entity chain, deep nesting, wide attribute list, huge names, duplicated expanded names across prefixes, unread entity reference, `&#0;`, overlong UTF-8, lone surrogate UTF-8.
- Property/fuzz: `verify.property` for ref/escaping invariants, `blood test --fuzz`, split-invariance on random bytes; no traps allowed.
- Budget tests: `@budget(max_heap_allocs: 0)` wrappers over scanner/event fast paths; memory growth bounded by limits.
- Optional dev-time differential check against .NET `XmlReader`/Python expat over generated docs (not a CI dependency).

## 10. Milestones

| # | Deliverable | Exit criteria |
|---|---|---|
| M0 | Repo scaffolding: `package.blood` (`sangue_xml`, `caps: []`), `workspace.blood`, `blood-lint.json`, `.gitignore`/`.gitattributes`, CLI+examples members, `scripts/` | `blood check`/`lint` pass on the skeleton |
| M1 | Decode + tokenizer: Appendix F detect, UTF-8/16/ASCII/8859-1, BOM, EOL, Char/Name validation, spans, line/column, incremental state | Unit + chunk-invariance tests; lexical `not-wf` cases rejected |
| M2 | Document grammar + well-formedness + namespaces: elements/tags, attrs (CDATA normalization), references (predefined + char refs), comments/PI/CDATA, root rules, NS scope stack, `Reader` events, `Error` | Core suite `not-wf` and `valid` (non-DTD-dependent) pass; NS suite `not-wf` pass |
| M3 | DTD internal subset + entities: declaration grammars, entity frames/budgets, default attributes, non-CDATA normalization, PE/standalone rules, external Notify/Forbid | DTD/entity tests pass; core suite run with explained skips; attack corpus passes within defaults |
| M4 | `Document` tape + navigation + `Writer` + CLI `check`/`format`/`events` | Round-trip tests; CLI smoke; examples build |
| M5 | Performance: SIMD fast paths, scratch reuse, `parse_into`-style reuse, benchmarks/CLI bench, profile pass | Baseline benchmark table in `docs/design.md`; zero hot-path allocations asserted |
| M6 | Hardening + docs: fuzz/property runs, full suite runner, `README.md`, `AGENTS.md`, `docs/design.md`, `scripts/verify.ps1` | All gates green (`check`, `lint`, `test`, `build`, suite, `verify.ps1`) |

Post-v1 candidates (not started without a request): DTD validity checker mode; XML 1.1 flag; caller-supplied in-memory external-entity resolver; additional legacy encodings; incremental `Writer`; optional typed mapping layer built on `Reader`/`Document`.

## 11. Risks and open decisions

- **Scope of "spec compliant":** this plan chooses the non-validating conformance class (which still requires internal-subset processing). If validating DTD support is expected in v1, M3 grows substantially and the milestone order should absorb a V1.5 validity layer. Stated explicitly rather than assumed silently.
- **Encodings:** UTF-8/UTF-16 (spec-required) + US-ASCII/ISO-8859-1 are in v1. The official suite's Japanese and other legacy-encoding cases will be listed as out of scope until an encoding table is added; all such `not-wf` cases still fail (for a different reason) and valid ones are reported as skips, never silently passed.
- **DTD/entity complexity** (entity frames feeding markup back into the parser) is the largest correctness risk; M3 gets dedicated production-level tests and the W3C suite is the arbiter.
- **Dependency tooling:** `blood pkg add/lock` currently fails on this machine (`git ... unable to access 'NUL'`). The zero-dependency decision avoids it; the W3C suite is fetched by plain HTTP in the runner script, not via `blood pkg`.
- **External entities:** default `.Notify` (spec-conformant, no I/O, reference preserved) vs `.Forbid` (stricter). Both exist; docs must make the default's behavior unmistakable so users do not expect external entity content.
- **Existing `xml` package overlap:** `sangue_xml` does not replace or modify compiler-bundled `xml`; if upstream wants to converge later, the tokenizer boundary is designed to be liftable.

## Sources

- W3C XML 1.0 (Fifth Edition): <https://www.w3.org/TR/xml/> — especially §2.2, §2.8, §2.11, §3.3.3, §4.3.3, §4.4.3, §4.4.4, §5.1, Appendix F.
- Namespaces in XML 1.0 (Third Edition): <https://www.w3.org/TR/xml-names/>.
- W3C XML Conformance Test Suite 2013-09-23: <https://www.w3.org/XML/Test/xmlts20130923.tar.gz> (counts verified locally: 2,586 core tests across 21 catalogs + 48 NS 1.0 tests).
- CloudNimble/XmlEssentials spec: <https://github.com/CloudNimble/XmlEssentials> (`spec/00-overview.md`, `01-identity-and-decisions.md`, `02-xml-fidelity.md`, `03-architecture.md`, `04-api-reader.md`, `17-alternatives.md`, `18-security.md`, `23-optimization.md`).
- Blood `xml` package README and source layout: <https://github.com/anomalyco/blood/tree/dev/pkg/xml>.
- Blood `yaml` package README: <https://github.com/anomalyco/blood/tree/dev/pkg/yaml>.
- Blood skill: <https://github.com/anomalyco/blood/blob/dev/skills/blood/SKILL.md>; local guides `blood guide packages|style|perf|bytes|testing`.
- Sibling repo conventions: `D:\GitHub\sangue-kdl` (`README.md`, `AGENTS.md`, `docs/design.md`, `scripts/`).
- quick-xml: <https://github.com/tafia/quick-xml>; roxmltree: <https://github.com/RazrFalcon/roxmltree>; Expat billion-laughs API: `expat/lib/expat.h` (`XML_SetBillionLaughsAttackProtection*`).
- OWASP XXE Prevention Cheat Sheet: <https://cheatsheetseries.owasp.org/cheatsheets/XML_External_Entity_Prevention_Cheat_Sheet.html>.
