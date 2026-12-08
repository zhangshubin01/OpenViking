import { describe, expect, it } from 'vitest'

import { formatTime } from './format'

describe('formatTime', () => {
  it('renders local time on a 24-hour clock without am/pm', () => {
    const formatted = formatTime('2026-12-08T13:47:50.612463+00:00')
    const date = new Date('2026-12-08T13:47:50.612463+00:00')
    const pad = (n: number) => String(n).padStart(2, '0')

    expect(formatted).toBe(
      `${date.getFullYear()}.${pad(date.getMonth() + 1)}.${pad(date.getDate())} ${pad(date.getHours())}:${pad(date.getMinutes())}:${pad(date.getSeconds())}`,
    )
    expect(formatted).not.toMatch(/am|pm/)
  })

  it('keeps unknown values untouched', () => {
    expect(formatTime(undefined)).toBe('-')
    expect(formatTime('not-a-date')).toBe('not-a-date')
  })
})
