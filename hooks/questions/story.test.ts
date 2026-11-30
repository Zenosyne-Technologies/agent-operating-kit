import { expect, test } from 'claude-code/testing'

import { COLOR, STORY, storyIndex, type CardState } from './card'
import { STORY_COLOR, storySvg } from './story'

const STATES: CardState[] = ['waiting', 'gate', 'answered', 'untrusted']
const count = (text: string, part: string) => text.split(part).length - 1

test('story: five dots and five labels in at most 2 KB, for every step and state', () => {
  for (const state of STATES) {
    for (let index = 0; index < STORY.length; index++) {
      const { source, alt } = storySvg(index, COLOR[state], `step ${index + 1}`)
      expect(alt).toBe(`step ${index + 1}`)
      expect(source.length).toBeLessThanOrEqual(2048)
      expect(source.startsWith('<svg xmlns="http://www.w3.org/2000/svg"')).toBe(true)
      expect(source.endsWith('</svg>')).toBe(true)
      expect(count(source, '<circle class="d')).toBe(5)
      expect(count(source, '<text ')).toBe(5)
      for (const label of STORY) expect(source).toContain(`>${label}</text>`)
      // The steps behind are done, one is current, the rest are still to come.
      expect(count(source, 'class="d done"')).toBe(index)
      expect(count(source, 'class="d now"')).toBe(1)
      expect(count(source, 'class="d next"')).toBe(STORY.length - 1 - index)
      expect(count(source, 'class="l now"')).toBe(1)
    }
  }
})

test('story: the state colour is a concrete one, legible on light and dark, never a theme key', () => {
  for (const state of STATES) {
    const { source } = storySvg(storyIndex(state), COLOR[state], state)
    expect(source).toContain(STORY_COLOR[COLOR[state]]!)
    expect(source).not.toContain(COLOR[state])
    expect(source).not.toContain('currentColor')
  }
  expect(new Set(STATES.map(s => STORY_COLOR[COLOR[s]])).size).toBe(4)
  for (const hex of Object.values(STORY_COLOR)) expect(hex).toMatch(/^#[0-9A-F]{6}$/)
})

test('story: a raw colour is drawn as given; anything else falls back to the neutral, never into the markup', () => {
  expect(storySvg(2, '#3366cc', 'x').source).toContain('#3366cc')
  expect(storySvg(2, '#36C', 'x').source).toContain('#36C')
  for (const bad of ['red"/><script>alert(1)</script>', 'url(#x)', 'subtle', '', '#12', 'rgb(1,2,3)']) {
    const { source } = storySvg(2, bad, 'x')
    if (bad !== '') expect(source).not.toContain(bad)
    expect(source).not.toContain('<script')
    expect(source).toContain(STORY_COLOR.neutral!)
  }
})

test('story: an index outside the story is held to its ends', () => {
  expect(storySvg(-3, 'warning', 'x').source).toBe(storySvg(0, 'warning', 'x').source)
  expect(storySvg(99, 'warning', 'x').source).toBe(storySvg(4, 'warning', 'x').source)
  expect(storySvg(2.6, 'warning', 'x').source).toBe(storySvg(2, 'warning', 'x').source)
  expect(storySvg(Number.NaN, 'warning', 'x').source).toBe(storySvg(0, 'warning', 'x').source)
})

test('story: the drawing runs nothing and reaches nowhere', () => {
  const { source } = storySvg(2, 'warning', 'x')
  for (const part of ['<script', 'href', 'http://', 'https://', 'onload', '<foreignObject', '<image', '@import', 'url(']) {
    // The one address allowed is the SVG namespace itself.
    expect(source.replace('xmlns="http://www.w3.org/2000/svg"', '')).not.toContain(part)
  }
})
