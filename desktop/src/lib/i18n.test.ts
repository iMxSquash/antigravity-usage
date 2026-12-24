import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import rawCatalog from '../../../Localization/Localizable.xcstrings?raw'
import desktopStrings from './desktop-strings.json'
import errorsSource from './errors.ts?raw'
import formatSource from './format.ts?raw'
import { locale, setLanguage, strings, t } from './i18n'

const catalog = JSON.parse(rawCatalog)

beforeEach(() => setLanguage('en'))
afterEach(() => {
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
})

describe('strings', () => {
  it('never reuses a catalog key for a desktop string', () => {
    expect(Object.keys(desktopStrings.strings).filter((key) => key in catalog.strings)).toEqual([])
  })

  it('merges the catalog and the desktop strings', () => {
    setLanguage('fr')
    expect(t('Weekly')).toBe(catalog.strings['Weekly'].localizations.fr.stringUnit.value)
    expect(t('Settings…')).toBe('Réglages…')
    expect(t('Version %@', '1.2')).toBe('Version 1.2')
  })

  it.each([
    ['format.ts', formatSource],
    ['errors.ts', errorsSource],
  ])('has every key used in %s', (_, source) => {
    const keys = [...source.matchAll(/\bt\('([^']*)'/g)].map((match) => match[1])
    // Every call passes a literal key, so none escapes the check below.
    expect(keys).toHaveLength(source.match(/\bt\(/g)!.length)
    expect(keys.filter((key) => !(key in strings))).toEqual([])
  })
})

describe('setLanguage and locale', () => {
  it.each([
    ['fr-CA', 'fr-CA'],
    ['FR', 'fr'],
    ['en-GB', 'en-GB'],
    ['de-DE', 'en-DE'],
    ['zh-Hant-TW', 'en-TW'],
  ])('null follows the system language %s', (systemLanguage, expectedLocale) => {
    vi.stubGlobal('navigator', { language: systemLanguage })
    setLanguage(null)
    expect(locale()).toBe(expectedLocale)
  })

  it('keeps the region of the system when a language is chosen', () => {
    vi.stubGlobal('navigator', { language: 'en-GB' })
    setLanguage('fr')
    expect(locale()).toBe('fr-GB')
  })
})

describe('t', () => {
  it('returns the key when there is no English entry', () => {
    expect(t('Weekly')).toBe('Weekly')
  })

  it('fills positional specifiers', () => {
    expect(t('%@: %lld%% left', 'Gemini', 25)).toBe('Gemini: 25% left')
    expect(t('Unlisted %2$@ %1$lld', 1, 'a')).toBe('Unlisted a 1')
    setLanguage('fr')
    expect(t('%@: %lld%% left', 'Gemini', 25)).toBe('Gemini\u00a0: il reste 25\u00a0%')
  })

  it('fills non-positional specifiers in order, without formatting numbers', () => {
    expect(t('Unlisted %@ %d %lld %%', 'a', 1000, 2)).toBe('Unlisted a 1000 2 %')
  })

  it('leaves specifiers inside arguments alone', () => {
    expect(t('%@ limit', '100%% $& %@')).toBe('100%% $& %@ limit')
  })

  it('picks the plural form', () => {
    expect(t('%lld minutes', 1)).toBe('1 minute')
    expect(t('%lld minutes', 5)).toBe('5 minutes')
    setLanguage('fr')
    expect(t('%lld minutes', 1)).toBe('Toutes les minutes')
  })

  it('uses the singular for 0 in French', () => {
    setLanguage('fr')
    const { one } = catalog.strings['%lld%% used'].localizations.fr.variations.plural
    expect(t('%lld%% used', 0)).toBe(one.stringUnit.value.replace('%lld', '0').replace('%%', '%'))
  })

  it('falls back to the other form when the category is missing', () => {
    setLanguage('fr')
    // French has a "many" category for millions, which the catalog does not define.
    expect(t('%lld percent used', 1_000_000)).toBe('1000000 pour cent utilisés')
  })

  it('warns once for a key missing from the strings', () => {
    const warn = vi.spyOn(console, 'warn').mockImplementation(() => {})
    expect(t('Missing key')).toBe('Missing key')
    t('Missing key')
    t('Weekly')
    expect(warn).toHaveBeenCalledTimes(1)
  })
})
