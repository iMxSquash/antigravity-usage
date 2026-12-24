import { beforeEach, describe, expect, it } from 'vitest'
import { describeError } from './errors'
import { setLanguage } from './i18n'
import type { AppError } from './ipc'

beforeEach(() => setLanguage('en'))

const noSummary = 'No quota summary is available for this account.'

describe('describeError', () => {
  it.each<[string, AppError, string]>([
    [
      'cliNotFound',
      { kind: 'cliNotFound', searchedPaths: ['/a/agy', '/b/agy'] },
      'Antigravity CLI not found. Searched:\n/a/agy\n/b/agy',
    ],
    [
      'authenticationRequired',
      { kind: 'cli', detail: { kind: 'authenticationRequired' } },
      'Not signed in. Run "antigravity" in a terminal once to sign in.',
    ],
    ['timedOut', { kind: 'cli', detail: { kind: 'timedOut' } }, 'The Antigravity CLI did not answer in time.'],
    [
      'launchFailed',
      { kind: 'cli', detail: { kind: 'launchFailed', reason: 'denied' } },
      'Could not start the Antigravity CLI: denied',
    ],
    [
      'terminatedBySignal',
      { kind: 'cli', detail: { kind: 'terminatedBySignal', signal: 9 } },
      'The Antigravity CLI stopped unexpectedly (signal 9).',
    ],
    [
      'exitFailure',
      { kind: 'cli', detail: { kind: 'exitFailure', code: 2, message: 'boom' } },
      'The Antigravity CLI failed (exit 2). boom',
    ],
    ['commandFailed', { kind: 'decode', detail: { kind: 'commandFailed', status: 'ERROR', message: 'boom' } }, 'boom'],
    [
      'commandFailed without a message',
      { kind: 'decode', detail: { kind: 'commandFailed', status: 'ERROR', message: '' } },
      noSummary,
    ],
    ['missingData', { kind: 'decode', detail: { kind: 'missingData', message: 'boom' } }, 'boom'],
    ['missingData without a message', { kind: 'decode', detail: { kind: 'missingData', message: '' } }, noSummary],
    [
      'malformed',
      { kind: 'decode', detail: { kind: 'malformed', detail: 'x' } },
      'Unexpected output from the Antigravity CLI. It may have changed format.',
    ],
    ['io', { kind: 'io', detail: 'disk full' }, 'disk full'],
  ])('%s', (_, error, expected) => {
    expect(describeError(error)).toBe(expected)
  })
})
