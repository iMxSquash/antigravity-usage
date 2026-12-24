import rawCatalog from '../../../Localization/Localizable.xcstrings?raw'
import desktopStrings from './desktop-strings.json'
import type { Settings } from './ipc'

type Language = NonNullable<Settings['languageCode']>

interface StringUnit {
  stringUnit: { value: string }
}

interface Localization extends Partial<StringUnit> {
  variations?: { plural: Partial<Record<Intl.LDMLPluralRule, StringUnit>> & { other: StringUnit } }
}

/** When `en` is missing, the key itself is the English text. */
type Strings = Record<string, { localizations?: Partial<Record<Language, Localization>> }>

export const strings: Strings = {
  ...(JSON.parse(rawCatalog) as { strings: Strings }).strings,
  ...desktopStrings.strings,
}

const systemLanguage = (): Language => (navigator.language.toLowerCase().startsWith('fr') ? 'fr' : 'en')

let language = systemLanguage()

/**
 * `null` follows the system. Each window calls this with `snapshot.settings.languageCode` on every snapshot,
 * then renders again: `t` is not reactive by itself.
 */
export function setLanguage(code: Language | null) {
  language = code ?? systemLanguage()
}

/** The shown language with the user's region, which keeps their 12/24-hour clock, like `AppLocale` in Swift. */
export function locale(): string {
  const { region } = new Intl.Locale(navigator.language)
  return region ? `${language}-${region}` : language
}

const warnedKeys = new Set<string>()

/** Localizes a catalog key and fills its `%@`, `%lld` and `%d` specifiers, positional or not. */
export function t(key: string, ...args: (string | number)[]): string {
  if (import.meta.env.DEV && !(key in strings) && !warnedKeys.has(key)) {
    warnedKeys.add(key)
    console.warn(`Missing localization key: ${key}`)
  }
  const localizations = strings[key]?.localizations
  return format(template(localizations?.[language] ?? localizations?.en, args) ?? key, args)
}

function template(localization: Localization | undefined, args: (string | number)[]): string | undefined {
  const plural = localization?.variations?.plural
  if (!plural) return localization?.stringUnit?.value
  const count = args.find((arg) => typeof arg === 'number')
  const category = count === undefined ? 'other' : new Intl.PluralRules(language).select(count)
  return (plural[category] ?? plural.other).stringUnit.value
}

function format(template: string, args: (string | number)[]): string {
  let next = 0
  return template.replace(/%(?:%|(?:(\d+)\$)?(?:@|lld|d))/g, (specifier, position?: string) => {
    if (specifier === '%%') return '%'
    return String(args[position ? Number(position) - 1 : next++])
  })
}
