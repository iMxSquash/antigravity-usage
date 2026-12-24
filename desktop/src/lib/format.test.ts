import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import {
  displayedPercent,
  displayOrder,
  elapsedFraction,
  formatCredits,
  panelTitle,
  resetCaption,
  resetSpoken,
  spokenWindow,
} from './format'
import { setLanguage } from './i18n'
import type { QuotaBucket } from './ipc'

const MINUTE = 60
const HOUR = 60 * MINUTE
const DAY = 24 * HOUR
const now = new Date('2026-12-01T10:00:00Z')
const after = (seconds: number) => new Date(now.getTime() + seconds * 1000)

function useSystemLanguage(language: string) {
  vi.stubGlobal('navigator', { language })
  setLanguage(null)
}

function bucket(window: string, resetsIn: number | null, overrides: Partial<QuotaBucket> = {}): QuotaBucket {
  return {
    id: 'id',
    name: 'Daily',
    detail: '',
    window,
    remainingFraction: 0.3,
    resetTime: resetsIn === null ? null : after(resetsIn).toISOString(),
    isDisabled: false,
    remainingPercent: 30,
    level: 'normal',
    ...overrides,
  }
}

beforeEach(() => useSystemLanguage('en-US'))
afterEach(() => vi.unstubAllGlobals())

describe('resetCaption', () => {
  it.each([
    [30, 'resets in 1 min'],
    [3 * HOUR + 30, 'resets in 3 h 0 min'],
    [DAY - 1, 'resets in 23 h 59 min'],
    [0.9, 'resetting now'],
    [0, 'resetting now'],
    [-5, 'resetting now'],
  ])('at %s s gives "%s"', (seconds, expected) => {
    expect(resetCaption(after(seconds), now)).toBe(expected)
  })

  it('shows the weekday and time from one day on', () => {
    // Built here because ICU versions differ on the space before AM.
    const time = new Intl.DateTimeFormat('en-US', { hour: 'numeric', minute: '2-digit' }).format(after(2 * DAY))
    expect(resetCaption(after(2 * DAY), now)).toBe(`resets Thu ${time}`)
    expect(resetCaption(after(DAY), now)).toMatch(/^resets Wed /)
  })

  it('is localized in French', () => {
    useSystemLanguage('fr-FR')
    expect(resetCaption(after(2 * DAY), now)).toBe('réinitialisation jeu. à 10:00')
  })
})

describe('resetSpoken', () => {
  /** Node 22 has no `Intl.DurationFormat`: replace it so both branches run everywhere. */
  const stubDurationFormat = (value: unknown) =>
    vi.stubGlobal('Intl', Object.create(Intl, { DurationFormat: { value } }))

  it.each([
    [3 * HOUR + 5 * MINUTE, { hours: 3, minutes: 5 }],
    [3 * HOUR, { hours: 3 }],
    [5 * MINUTE, { minutes: 5 }],
  ])('at %s s formats full words without zero units', (seconds, expected) => {
    const format = vi.fn((_duration: object) => 'full words')
    const constructed = vi.fn()
    stubDurationFormat(
      class {
        format = format
        constructor(...args: unknown[]) {
          constructed(...args)
        }
      },
    )
    expect(resetSpoken(after(seconds), now)).toBe('resets in full words')
    expect(constructed).toHaveBeenCalledWith('en-US', { style: 'long' })
    // toStrictEqual, so that an undefined unit does not pass as an absent one.
    expect(format.mock.calls[0][0]).toStrictEqual(expected)
  })

  it('falls back to the caption without Intl.DurationFormat', () => {
    stubDurationFormat(undefined)
    expect(resetSpoken(after(3 * HOUR + 5 * MINUTE), now)).toBe('resets in 3 h 5 min')
  })

  it('uses the full weekday, and the same wording once the time has passed', () => {
    expect(resetSpoken(after(2 * DAY), now)).toMatch(/^resets Thursday /)
    expect(resetSpoken(after(-5), now)).toBe('resetting now')
  })
})

// Same values as the `elapsed_fraction` tests in src-tauri/src/core/models.rs.
describe('elapsedFraction', () => {
  it('follows the length of the window', () => {
    expect(elapsedFraction(bucket('5h', 4 * HOUR), now)).toBeCloseTo(0.2, 9)
    expect(elapsedFraction(bucket('weekly', 84 * HOUR), now)).toBeCloseTo(0.5, 9)
  })

  it('clamps out of range', () => {
    expect(elapsedFraction(bucket('5h', -HOUR), now)).toBe(1)
    expect(elapsedFraction(bucket('5h', 6 * HOUR), now)).toBe(0)
  })

  it('is null in unknown cases', () => {
    expect(elapsedFraction(bucket('5h', null), now)).toBeNull()
    expect(elapsedFraction(bucket('weekly', HOUR, { isDisabled: true }), now)).toBeNull()
    expect(elapsedFraction(bucket('daily', HOUR), now)).toBeNull()
  })
})

describe('bucket labels', () => {
  it('orders the session first, then weekly, then the rest in place', () => {
    const windows = ['monthly', 'weekly', 'daily', '5h']
    expect(windows.sort((a, b) => displayOrder(a) - displayOrder(b))).toEqual(['5h', 'weekly', 'monthly', 'daily'])
  })

  it.each([
    ['5h', 'Session (5 h)', '5-hour limit'],
    ['weekly', 'Weekly', 'weekly limit'],
    ['daily', 'Daily', 'Daily limit'],
  ])('names the %s window', (window, title, spoken) => {
    expect(panelTitle(bucket(window, null))).toBe(title)
    expect(spokenWindow(bucket(window, null))).toBe(spoken)
  })
})

describe('numbers', () => {
  it('shows the remaining or used percent', () => {
    expect(displayedPercent(bucket('5h', null), false)).toBe(30)
    expect(displayedPercent(bucket('5h', null), true)).toBe(70)
    expect(displayedPercent(bucket('5h', null, { remainingPercent: 0 }), true)).toBe(100)
    expect(displayedPercent(bucket('5h', null, { remainingPercent: null }), true)).toBeNull()
  })

  it('formats credits with at most two decimals, in the shown language', () => {
    expect(formatCredits(1234.567)).toBe('1,234.57')
    expect(formatCredits(12)).toBe('12')
    useSystemLanguage('fr-FR')
    expect(formatCredits(12.5)).toBe('12,5')
  })
})
