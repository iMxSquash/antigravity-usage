// Mirrors the JSON built in src-tauri/src/snapshot.rs and src-tauri/src/settings.rs.
import { invoke } from '@tauri-apps/api/core'
import { listen, type UnlistenFn } from '@tauri-apps/api/event'

export type QuotaLevel = 'normal' | 'low' | 'exhausted'

export interface QuotaBucket {
  id: string
  name: string
  detail: string
  /** `weekly`, `5h`, or another name given by the CLI. */
  window: string
  /** From 0 to 1. `null` when unknown, which never means exhausted. */
  remainingFraction: number | null
  /** RFC 3339 date. */
  resetTime: string | null
  isDisabled: boolean
  remainingPercent: number | null
  level: QuotaLevel | null
}

export interface QuotaGroup {
  name: string
  shortName: string
  detail: string
  buckets: QuotaBucket[]
}

export interface QuotaReport {
  summary: string
  groups: QuotaGroup[]
}

export interface Credits {
  remaining: number
  upgradeUrl: string | null
}

export interface Settings {
  /** Seconds. */
  refreshInterval: number
  /** `null` means all groups. */
  menuBarGroup: string | null
  menuBarWindow: 'mostConstrained' | 'fiveHour' | 'weekly'
  showsTimeMarkerInMenuBar: boolean
  panelGroup: string | null
  menuBarStyle: 'iconAndPercent' | 'iconOnly' | 'percentOnly'
  showsUsedPercent: boolean
  usesStatusColors: boolean
  notificationsEnabled: boolean
  alertThresholds: number[]
  notifyOnReset: boolean
  /** `null` follows the system. */
  languageCode: 'en' | 'fr' | null
  /** Empty means auto-detect. */
  cliPathOverride: string
  launchAtLogin: boolean
}

export type CliError =
  | { kind: 'launchFailed'; reason: string }
  | { kind: 'authenticationRequired' }
  | { kind: 'timedOut' }
  | { kind: 'exitFailure'; code: number; message: string }
  | { kind: 'terminatedBySignal'; signal: number }

export type DecodeError =
  | { kind: 'commandFailed'; status: string; message: string }
  | { kind: 'missingData'; message: string }
  | { kind: 'malformed'; detail: string }

export type AppError =
  | { kind: 'cliNotFound'; searchedPaths: string[] }
  | { kind: 'cli'; detail: CliError }
  | { kind: 'decode'; detail: DecodeError }
  | { kind: 'io'; detail: string }

export interface Snapshot {
  report: QuotaReport | null
  credits: Credits | null
  /** RFC 3339 date. */
  lastUpdated: string | null
  error: AppError | null
  isRefreshing: boolean
  settings: Settings
  /** The bucket the tray icon follows; `null` means no active limit. */
  headlineBucketId: string | null
  demo: boolean
}

export type QuotaAlert =
  | { kind: 'thresholdCrossed'; groupName: string; bucket: QuotaBucket; threshold: number }
  | { kind: 'reset'; groupName: string; bucket: QuotaBucket }

export type SettingsTab = 'general' | 'tray' | 'notifications' | 'about'

export const getSnapshot = () => invoke<Snapshot>('get_snapshot')
/** Resolves at once when a refresh is already running; that one then starts over. */
export const refresh = () => invoke<void>('refresh')
export const refreshIfStale = () => invoke<void>('refresh_if_stale')
/** Keep rendering from `onSnapshot`: a newer event may arrive before this result. */
export const updateSettings = (patch: Partial<Settings>) => invoke<Snapshot>('update_settings', { patch })
export const detectedCliPath = () => invoke<string | null>('detected_cli_path')
export const showSettings = (tab?: SettingsTab) => invoke<void>('show_settings', { tab })
export const hidePanel = () => invoke<void>('hide_panel')
export const quit = () => invoke<void>('quit')

export const onSnapshot = (callback: (snapshot: Snapshot) => void) => subscribe('snapshot-changed', callback)
export const onAlerts = (callback: (alerts: QuotaAlert[]) => void) => subscribe('quota-alerts', callback)
export const onSettingsTab = (callback: (tab: SettingsTab) => void) => subscribe('settings-tab', callback)

function subscribe<T>(event: string, callback: (payload: T) => void): Promise<UnlistenFn> {
  return listen<T>(event, ({ payload }) => callback(payload))
}
