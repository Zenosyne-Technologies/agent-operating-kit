import { expect, test } from 'claude-code/testing'

import { COLOR, STORY, storyIndex, type CardState } from './card'
import { MINI_SIZE, STORY_COLOR, STORY_SIZE, storyMini, storySvg } from './story'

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

test('story: every label is drawn at full strength, and stays legible at the smallest width a card draws it', () => {
  const { source } = storySvg(1, 'warning', 'x')
  // No label is faded: the steps to come are told by their hollow dots, not by a fainter word.
  expect(source).not.toContain('.l.next')
  expect(count(source, 'opacity')).toBe(2)
  // 10px labels in a 280px drawing: at the smallest width the pane draws it, a label is still 8px or more.
  expect(source).toContain('.l{font:10px')
  expect((10 * STORY_SIZE.minWidth) / STORY_SIZE.width).toBeGreaterThanOrEqual(8)
  expect(STORY_SIZE.minWidth).toBeLessThanOrEqual(STORY_SIZE.width)
})

test('story: the mini stepper is five dots and no label, in at most 1 KB, for every step and state', () => {
  for (const state of STATES) {
    for (let index = 0; index < STORY.length; index++) {
      const { source, alt } = storyMini(index, COLOR[state], `step ${index + 1}`)
      expect(alt).toBe(`step ${index + 1}`)
      expect(source.length).toBeLessThanOrEqual(1024)
      expect(source.startsWith('<svg xmlns="http://www.w3.org/2000/svg"')).toBe(true)
      expect(source.endsWith('</svg>')).toBe(true)
      expect(source).toContain(`width="${MINI_SIZE.width}" height="${MINI_SIZE.height}"`)
      expect(count(source, '<circle class="d')).toBe(5)
      expect(count(source, '<text')).toBe(0)
      for (const label of STORY) expect(source).not.toContain(label)
      expect(count(source, 'class="d done"')).toBe(index)
      expect(count(source, 'class="d now"')).toBe(1)
      expect(count(source, 'class="d next"')).toBe(STORY.length - 1 - index)
    }
  }
  // Small enough to sit in a line of text.
  expect(MINI_SIZE.height).toBeLessThanOrEqual(16)
  expect(MINI_SIZE.width).toBeLessThanOrEqual(80)
})

test('story: the mini stepper takes a colour as the full one does, holds the index to its ends, and runs nothing', () => {
  for (const state of STATES) {
    const { source } = storyMini(storyIndex(state), COLOR[state], state)
    expect(source).toContain(STORY_COLOR[COLOR[state]]!)
    expect(source).not.toContain(COLOR[state])
    expect(source).not.toContain('currentColor')
  }
  expect(storyMini(2, '#3366cc', 'x').source).toContain('#3366cc')
  for (const bad of ['red"/><script>alert(1)</script>', 'url(#x)', 'subtle', '', '#12', 'rgb(1,2,3)']) {
    const { source } = storyMini(2, bad, 'x')
    if (bad !== '') expect(source).not.toContain(bad)
    expect(source).not.toContain('<script')
    expect(source).toContain(STORY_COLOR.neutral!)
  }
  expect(storyMini(-3, 'warning', 'x').source).toBe(storyMini(0, 'warning', 'x').source)
  expect(storyMini(99, 'warning', 'x').source).toBe(storyMini(4, 'warning', 'x').source)
  expect(storyMini(Number.NaN, 'warning', 'x').source).toBe(storyMini(0, 'warning', 'x').source)
  const { source } = storyMini(2, 'warning', 'x')
  for (const part of ['<script', 'href', 'http://', 'https://', 'onload', '<foreignObject', '<image', '@import', 'url(']) {
    expect(source.replace('xmlns="http://www.w3.org/2000/svg"', '')).not.toContain(part)
  }
})
