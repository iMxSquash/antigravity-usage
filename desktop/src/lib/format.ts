// Port of Sources/AntigravityUsage/QuotaFormatting.swift.
import { locale, t } from './i18n'
import type { QuotaBucket } from './ipc'

const SECONDS_PER_MINUTE = 60
const SECONDS_PER_HOUR = 3_600
const SECONDS_PER_DAY = 86_400

/** Same lengths as `QuotaWindow::duration` in src-tauri/src/core/models.rs. */
const WINDOW_SECONDS = new Map([
  ['5h', 5 * SECONDS_PER_HOUR],
  ['weekly', 7 * SECONDS_PER_DAY],
])

/** "resets Thu 11:45", "resets in 3 h 5 min", or "resetting now" once the time has passed. */
export const resetCaption = (reset: Date, now: Date) => describe(reset, now, 'short', shortCountdown)

/** Same as `resetCaption` with full words, for screen readers. */
export const resetSpoken = (reset: Date, now: Date) => describe(reset, now, 'long', spokenCountdown)

function describe(
  reset: Date,
  now: Date,
  weekday: 'short' | 'long',
  countdown: (hours: number, minutes: number) => string,
): string {
  const total = Math.trunc((reset.getTime() - now.getTime()) / 1000)
  if (total <= 0) return t('resetting now')
  if (total >= SECONDS_PER_DAY) {
    // Day and time as separate arguments, so French can put "à" between them.
    const day = new Intl.DateTimeFormat(locale(), { weekday }).format(reset)
    const time = new Intl.DateTimeFormat(locale(), { hour: 'numeric', minute: '2-digit' }).format(reset)
    return t('resets %@ %@', day, time)
  }
  const hours = Math.floor(total / SECONDS_PER_HOUR)
  // Never show "0 min" while the reset is still ahead.
  const minutes = Math.max(Math.floor((total % SECONDS_PER_HOUR) / SECONDS_PER_MINUTE), hours > 0 ? 0 : 1)
  return t('resets in %@', countdown(hours, minutes))
}

function shortCountdown(hours: number, minutes: number): string {
  return hours > 0 ? t('%lld h %lld min', hours, minutes) : t('%lld min', minutes)
}

/** Missing from the ES2023 types, and from older webviews. */
type DurationFormat = new (
  locale: string,
  options: { style: 'long' },
) => { format(duration: { hours?: number; minutes?: number }): string }

function spokenCountdown(hours: number, minutes: number): string {
  const { DurationFormat } = Intl as unknown as { DurationFormat?: DurationFormat }
  if (!DurationFormat) return shortCountdown(hours, minutes)
  return new DurationFormat(locale(), { style: 'long' }).format({
    ...(hours > 0 && { hours }),
    ...(minutes > 0 && { minutes }),
  })
}

/** Share of the window already elapsed, from 0 to 1. `null` when disabled, without a reset time or of unknown length. */
export function elapsedFraction(bucket: QuotaBucket, now: Date): number | null {
  const duration = WINDOW_SECONDS.get(bucket.window)
  if (bucket.isDisabled || !bucket.resetTime || !duration) return null
  const timeLeft = (new Date(bucket.resetTime).getTime() - now.getTime()) / 1000
  return Math.min(Math.max(1 - timeLeft / duration, 0), 1)
}

/** Sort key: session first, then weekly, then any window the CLI may add later. */
export function displayOrder(window: string): number {
  switch (window) {
    case '5h':
      return 0
    case 'weekly':
      return 1
    default:
      return 2
  }
}

/** Title in the panel: the 5-hour window is the session limit. */
export function panelTitle(bucket: QuotaBucket): string {
  switch (bucket.window) {
    case '5h':
      return t('Session (5 h)')
    case 'weekly':
      return t('Weekly')
    default:
      return bucket.name
  }
}

/** Spoken form for screen readers, e.g. "weekly limit". */
export function spokenWindow(bucket: QuotaBucket): string {
  switch (bucket.window) {
    case '5h':
      return t('5-hour limit')
    case 'weekly':
      return t('weekly limit')
    default:
      return t('%@ limit', bucket.name)
  }
}

export function displayedPercent({ remainingPercent }: QuotaBucket, showsUsed: boolean): number | null {
  if (remainingPercent === null) return null
  return showsUsed ? 100 - remainingPercent : remainingPercent
}

export const formatCredits = (credits: number) =>
  new Intl.NumberFormat(locale(), { maximumFractionDigits: 2 }).format(credits)
