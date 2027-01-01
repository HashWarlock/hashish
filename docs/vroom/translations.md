# Translation catalogs

The [V registry](../../hashish/internal/chord/translations.v) and [language renderer](../../hashish/internal/chord/translation_language.v) port the string catalog behavior of Chord’s [translations](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/surfaces/translations.ts), [language](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/surfaces/language.ts) and [messages](https://github.com/earendil-works/pi/blob/24110871cb139a4a4cfb77fcec32cc6ceb147708/packages/chord/src/surfaces/messages.ts). See the [pinned inventory](upstream.json) and [license](PI-LICENSE).

## Browser language and appearance

On a signed-in map, select the **globe** in the header to open **Your settings**. Choose **Language** to switch between English, German, Spanish, French, Japanese, Korean, Simplified Chinese and Traditional Chinese. Choose **Browser language** to follow the device again. Under **Theme**, select **System**, **Light** or **Dark**. The [dashboard tile theme](dashboard.md#choose-a-theme) and [terminal language](terminal.md#pick-a-language) are independent.

Under **Sign-ins**, choose **Sign out** to review the confirmation. Cancel to keep working or confirm to clear the current tab. Other signed-in tabs and saved preferences remain available.

An explicit language follows your sign-ins on the same primary data directory. Without a match, V checks your browser languages in order and falls back to English. An unavailable saved language stays visible until you replace or reset it. On a conflicting save or lost reply, check the reloaded setting before trying again. The client keeps the current draft. Separate directories do not synchronize.

The [V page builder](../../hashish/internal/roomlocale/page.v) receives up to 16 browser language tags. The host removes these hints before applying shared map filters. Only a permitted reader with a compatible private store can see and change the saved choices. Other views use device defaults. Language changes leave product records, conversation text and the shared index unchanged.

The [catalogs](../../hashish/internal/roomlocale/catalogs.v) cover map navigation, selected product and room actions, preferences, transcript detail, search, file headings, three plugin titles and [tab controls](dashboard.md#grouped-tabs). For products with code components or APIs, **Coding** opens the component list. **Map shortcuts** and its page-only storage warning are available in all eight languages. Some workspace screens, prompts and errors still use English. The [comparison and timings](quality.md#browser-language-and-appearance) cover the registered labels.

## Use the bundled plugin translations

Use one [reader](../../hashish/internal/roomlocale/localized.v) per selected language. Resolve the saved preference and the device languages once when opening a view. Replace the reader when the account or language changes. Keep the namespace view for repeated renders.

```v
import hashish
import json2

fn main() {
    reader := hashish.vroom_plugin_reader('de', ['en-US'])!
    info := reader.description('pi.markdown-documents')!
    println(info.title) // Markdown-Dokumente
    page := reader.messages('pi.things.page')!
    println(page.text('days', [json2.Any(3)])!) // 3 Tage
    transcript := reader.messages('pi.transcript')!
    println(transcript.cost_figure(1234)!) // 1,2 Tsd. $
}
```

The reader supports all [41 source namespaces](quality.md#localized-plugin-messages) and the 44 built-in plugin titles and descriptions in eight languages. Its text is presentation data. A plugin name in this catalog grants no permission to install, activate or invoke a plugin. Apply the caller's authorization before showing protected data. Escape the resulting text for its destination. The browser still receives a smaller [set of page labels](#browser-language-and-appearance).

The [English catalog API](plugin-testing.md#check-a-message-catalog) remains available to plugin authors who test source declarations with custom format locales. The localized reader resolves to one of the offered languages. It uses that language for numeric and calendar formats and UTC for timestamps. It keeps the English declaration as a fallback. Unknown plugins, namespaces, keys and malformed formatter calls return errors.

## Build a catalog

Pass local, approved catalogs to `chord.compose_translations(sources, patches)!`. The index belongs to the calling host. It copies message maps and keeps language selection local to each render.

- A `TranslationSource` declares a plugin, a namespace and an ordered list of `TranslationCatalog` values. Each catalog pairs a locale with a map of string keys to literal strings. The first catalog defines the permitted keys. A duplicate canonical locale replaces that catalog and keeps its position. An empty list, invalid source locale or invalid namespace rejects the declaration. Namespace characters are lowercase ASCII letters, digits and `@/._-`.
- A `TranslationPatch` contributes one catalog for a plugin, namespace and locale. An invalid locale is reported and skipped. A patch can supply a missing translation. It cannot introduce a key or establish a declaration.
- Contributions run in plugin name order. Within a plugin, declarations run first, then patches, each in input order. The first declaration owns the namespace. A catalog with `override: true` takes precedence over an ordinary one, regardless of order. Equal precedence keeps the first and reports the conflict. The declaration keeps its original catalogs even if another plugin wins.
- Inspect `index.locales` and `index.conflicts`. Use `index.owner(namespace)` to identify a declaration and `index.provider(namespace, locale)` to identify the selected catalog. Both return an optional plugin name.

## Render a message

Use `index.language(pick, preferred)!` to resolve a user choice and an ordered device preference list against all offered locales. An empty pick is unset. Use `chord.create_language(locale, index, preferred)!` for an explicit locale, even when there is no exact catalog. The language provides `locale`, date and number locale `formats`, text direction `dir` and a lookup `chain`. See the [supported locale profile](locale.md).

Call `lang.render(namespace, key)` for a known key. Call `lang.render_data(expected, data)` for a decoded message object with a string namespace, string key and list of parameters. Set `expected` to a specific namespace to reject foreign messages or to an empty string to accept any declared namespace. Literal string catalogs ignore parameter values. The result combines text and per-call reports.

| Lookup for Brazilian Portuguese | Result | Report |
| --- | --- | --- |
| The winning Brazilian catalog provides the key | Its text, including a deliberate empty string | None |
| A partial override omits a key in the original Brazilian catalog | The plugin’s own Brazilian text | None |
| Both omit it, but the Portuguese catalog provides it | Portuguese text | `fallback` with `used` equal to `pt` |
| No locale in the chain provides a declared key | Text from the original first catalog | `fallback` with empty `used` |
| An undeclared namespace, foreign namespace, unknown key or invalid parameter list | The key | `unknown` with the expected namespace |

String catalogs remain literal. The [native surface host](surfaces.md) also accepts approved V functions through a separate local catalog. It supplies the formatting locale explicitly. The wire object requires exactly three fields and up to 32 finite numbers, strings, booleans or nulls in the parameter list. A failed override produces a report without exception details and allows the original message to render. Apply the output rules for the destination, including [terminal filtering](terminal-filter.md).

## Reproduce the checks

Run from the Hashish root with Node 24 and a local Pi Git checkout containing the pinned revision.

```sh
npm ci --prefix test/integration --ignore-scripts --no-audit --no-fund
node scripts/vroom-translations-conformance.mjs /path/to/pi --check
node scripts/vroom-localized-messages-conformance.mjs /path/to/pi --check
.tools/v/v -cc gcc hashish/internal/roomlocale/localized_test.v
.tools/v/v -cc gcc hashish/internal/chord/translations_test.v
HASHISH_TRANSLATIONS_BENCH=1 .tools/v/v -cc gcc hashish/internal/chord/translations_test.v
```

The [generator](../../scripts/vroom-translations-conformance.mjs) verifies the Chord tree and executes the pinned pure functions over synthetic catalogs. The [V replay](../../hashish/internal/chord/translations_test.v) checks the [results](../../hashish/internal/chord/testdata/pi-translations.json) for 10 registry compositions, 73 owners, 100 catalog providers, nine conflicts and five invalid declarations. Its 41 language selections cover 305 message lookups with 183 reports. Fourteen messages used a base locale, 82 fell back to the first catalog and 87 reported an unknown message. Additional native tests cover invalid UTF-8, malformed wire fields, literal text and source map ownership.

The optional benchmark times one batch of 305 lookups against preselected languages. It measures wire field checks, key lookup, fallback and result allocation. The timer excludes file reads, registry construction, language selection, result validation and I/O. It prints 100 raw timings in nanoseconds after 10 warmups and computes nearest-rank percentiles.

Two runs on the shared Linux x86-64 machine (Xeon Platinum 8573C, V 0.5.3 `396bde5`, GCC 14.2.0, default build) gave similar medians and substantially different tails. Other builds ran in this workspace. These timings describe the observed load and do not establish a latency budget.

| Batch of 305 lookups | Median ms | p95 ms | p99 ms |
| --- | ---: | ---: | ---: |
| Run 1 | 0.230 | 23.532 | 41.038 |
| Run 2 | 0.226 | 1.492 | 2.866 |

<details>
<summary>Raw nanoseconds in sample order</summary>

```json
[
  {"revision":"24110871cb139a4a4cfb77fcec32cc6ceb147708","lookups":305,"warmup":10,"samples":100,"ns":[197416,338815,221489,203496,7100374,229919,203148,46303560,335057,205489,216664,7756262,210289,5195250,21826710,295958,191945,187902,39749394,23531932,437778,245886,204487,13041642,186327,9718034,164221,7228874,243949,207779,20537772,2079533,263136,241918,175027,175543,196251,202059,176110,183382,33984576,6221865,2240167,199208,6750075,8091396,273606,174155,171229,174003,209403,184218,14285927,201379,165820,196895,171483,209819,172909,208871,168216,169287,15596851,246835,3743936,212511,200679,235513,228996,218493,201027,41037515,9295482,281392,195723,193250,13583214,1808136,4660889,212227,196988,217658,413758,9734296,276550,250315,29814136,321733,5207002,3487688,269628,15450350,254823,197773,193152,194466,240729,198470,195449,15085520],"p50Ns":229919,"p95Ns":23531932,"p99Ns":41037515},
  {"revision":"24110871cb139a4a4cfb77fcec32cc6ceb147708","lookups":305,"warmup":10,"samples":100,"ns":[209492,289259,1492123,232675,735228,209854,240892,400377,202386,250018,299695,353672,1335286,204355,318897,382603,197721,202636,271584,401642,2102294,1505500,209445,1008539,184842,275575,182045,181042,191601,197017,187580,187763,233528,225502,183775,186207,203979,185207,225786,202192,181297,233570,323142,215159,189288,226921,177557,219382,175720,174196,267599,210120,178578,178285,200891,189984,182350,225156,292676,401402,186881,1012116,228496,191488,2866040,199546,254430,188837,192887,190882,297501,769924,448401,191835,420147,291337,255684,284807,207980,264764,216147,274745,276449,299133,244543,263060,281987,204392,199688,203422,374932,201365,1602933,226908,679870,6496941,220145,697218,198463,196375],"p50Ns":225502,"p95Ns":1492123,"p99Ns":2866040}
]
```

</details>
