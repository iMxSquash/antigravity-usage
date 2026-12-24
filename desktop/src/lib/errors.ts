// Port of `QuotaStore.describe` in Sources/AntigravityUsage/QuotaStore.swift.
import { t } from './i18n'
import type { AppError, CliError, DecodeError } from './ipc'

export function describeError(error: AppError): string {
  switch (error.kind) {
    case 'cliNotFound':
      return [t('Antigravity CLI not found. Searched:'), ...error.searchedPaths].join('\n')
    case 'cli':
      return describeCliError(error.detail)
    case 'decode':
      return describeDecodeError(error.detail)
    case 'io':
      return error.detail
  }
}

function describeCliError(error: CliError): string {
  switch (error.kind) {
    case 'authenticationRequired':
      return t('Not signed in. Run "antigravity" in a terminal once to sign in.')
    case 'timedOut':
      return t('The Antigravity CLI did not answer in time.')
    case 'launchFailed':
      return t('Could not start the Antigravity CLI: %@', error.reason)
    case 'terminatedBySignal':
      return t('The Antigravity CLI stopped unexpectedly (signal %d).', error.signal)
    case 'exitFailure':
      return t('The Antigravity CLI failed (exit %d). %@', error.code, error.message)
  }
}

function describeDecodeError(error: DecodeError): string {
  switch (error.kind) {
    case 'commandFailed':
    case 'missingData':
      return error.message || t('No quota summary is available for this account.')
    case 'malformed':
      return t('Unexpected output from the Antigravity CLI. It may have changed format.')
  }
}
