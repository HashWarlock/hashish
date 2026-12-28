# Choosing a catalog and a formatting locale

The [V locale functions](../../hashish/internal/chord/locale.v) use Chord’s ordering from the [pinned language module](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/surfaces/language.ts). Each call takes its own inputs. A host can serve users with different preferences without changing process state.

1. Pass canonical catalog tags in offer order. `resolve_locale` tries the user’s choice first. An empty choice means no selection.
2. If the choice has no match, try the device preferences in order. Skip invalid or unsupported tags. For each tag, `match_locale` tries the canonical tag and successively shorter prefixes. If none match, take the first offered locale with the same language and likely script.
3. If no preference matches, use English when available, then the first offered tag, then `en` for an empty list.
4. `format_locale` chooses the first canonical device tag of the same language and script, or the catalog tag. The [native surface formatters](surfaces.md#regional-formatting) use the result for decimal numbers and short UTC dates and times.

For example, `zh-TW` selects `zh-Hant` from `en`, `zh-Hans` and `zh-Hant`. With `zh` also offered, the exact base `zh` wins before the script comparison. An English catalog can use `en-IN` for formatting. The [direction rules](../../hashish/internal/chord/locale_script.v) check Chord’s ten right-to-left scripts after resolving explicit or likely script.

## Scope

Chord’s [canonicalLocale](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/surfaces/translations.ts) uses JavaScript Intl. The V implementation uses a bounded subset of its Unicode BCP 47 behavior.

- Input and canonical output are limited to 255 ASCII bytes. Supported components are a 2–3 or 5–8 letter language, optional script, optional region, distinct variants, an optional `u` keyword extension, and optional final `x` private use. The parser sorts variants and keywords, folds `true`, and handles the POSIX variant. It rejects duplicate keywords, Unicode extension attributes, transformed tags and other extensions.
- Language and region aliases are a finite set. The script table covers all two-letter language probes and selected three-letter languages, explicit scripts and regional exceptions. It includes all seven locales in Roam’s [translation plugin](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/apps/roam/plugins/translations/languages.ts). Catalog content is separate.
- Missing aliases, language-dependent region replacements, Unicode keyword aliases and rare likely subtags can differ from Intl. A structurally valid tag may retain a spelling that Intl would change. Unknown scripts compare equal to other unknown scripts within the same language and use left-to-right direction. This module performs no language registry lookup.

## Verification

The [comparison script](../../scripts/vroom-locale-conformance.mjs) reads two Git blobs at the Pi pin. It executes the reference locale functions with the local Node runtime. The [fixture](../../hashish/internal/chord/testdata/pi-locale.json) used Node 24, ICU 78.3 and CLDR 48.0. Review any differences after changing ICU or the Pi pin.

```sh
node scripts/vroom-locale-conformance.mjs /path/to/pi --check
.tools/v/v -cc gcc hashish/internal/chord/locale_test.v
```

[Native tests](../../hashish/internal/chord/locale_test.v) replay 676 two-letter script probes, 230 canonicalization inputs including 30 invalid tags, and 124 scenarios covering matching, resolution and formatting. Valid tags also check direction, script, fallback order and canonicalization stability. Separate tests cover input limits and unsupported extensions.
