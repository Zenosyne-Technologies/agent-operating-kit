// The story of a question as a small stepper for the desktop and mobile apps:
// five dots on a track with their labels (card.ts `STORY`), the steps behind
// filled and ticked, the current one larger with a ring, the rest hollow.
//
// An Svg is drawn as an image: it gets nothing of the session's theme, so a
// theme key cannot colour it and `currentColor` has nothing to inherit. Each
// state's theme key is mapped to one concrete colour that reads on a light and
// on a dark ground alike (3.5:1 or better against white and against the dark
// panel), and the neutral parts use one mid grey held to the same.
//
// `storyMini` is the same story for the band's one-line rows: five dots on a
// short track and no labels, small enough to sit in a line of text.
import { STORY } from './card'

/** A concrete colour per state colour key, and the neutral for the steps not reached. */
export const STORY_COLOR: Record<string, string> = {
  warning: '#C2710C',
  permission: '#6D72F5',
  success: '#1F9D55',
  error: '#DB4B4B',
  neutral: '#85857F',
}

const RAW = /^#(?:[0-9a-fA-F]{3}|[0-9a-fA-F]{6})$/

const W = 280
const H = 38
/**
 * The drawing's own size in CSS pixels; a narrower card scales it by its `viewBox`, never below `minWidth`:
 * there the 10px labels are still drawn 8px tall.
 */
export const STORY_SIZE = { width: W, height: H, minWidth: 224 } as const
const TRACK_Y = 11
const LABEL_Y = 32
const FIRST = 24
const STEP = (W - 2 * FIRST) / (STORY.length - 1)
/** Half the room a dot keeps clear of the track: the current dot's ring fits inside it. */
const CLEAR = 11
const FONT = "-apple-system,BlinkMacSystemFont,'Segoe UI',system-ui,sans-serif"

/** The step to draw as current: `index` held to the story's ends, 0 when it is no number. */
const held = (index: number): number => (Number.isFinite(index) ? Math.min(STORY.length - 1, Math.max(0, Math.floor(index))) : 0)

/** The colour to draw in: a state's concrete colour, a raw `#rgb` / `#rrggbb` as given, else the neutral. */
const paint = (color: string): string => STORY_COLOR[color] ?? (RAW.test(color) ? color : STORY_COLOR.neutral!)

/**
 * The stepper for the step at `index` (0 to 4, held to those ends). `color` is
 * a state's theme key (card.ts `COLOR`) or a raw `#rgb` / `#rrggbb`; anything
 * else draws in the neutral and never reaches the markup. `alt` is handed back
 * as given: it is the Svg's `alt`, what a reader who cannot see it is told.
 */
export function storySvg(index: number, color: string, alt: string): { source: string; alt: string } {
  const at = held(index)
  const c = paint(color)
  const n = STORY_COLOR.neutral!
  const x = (i: number) => FIRST + i * STEP
  const kind = (i: number) => (i < at ? 'done' : i === at ? 'now' : 'next')

  // The track between two dots, coloured as far as the story has come.
  const track = STORY.slice(1)
    .map((_, i) => `<path class="${i < at ? 'on' : 'off'}" d="M${x(i) + CLEAR} ${TRACK_Y}H${x(i + 1) - CLEAR}"/>`)
    .join('')
  const dots = STORY.map((_, i) => {
    const k = kind(i)
    const dot = `<circle class="d ${k}" cx="${x(i)}" cy="${TRACK_Y}" r="${k === 'now' ? 6 : k === 'done' ? 5.5 : 4.5}"/>`
    if (k === 'now') return `<circle class="ring" cx="${x(i)}" cy="${TRACK_Y}" r="9.5"/>${dot}`
    return k === 'done' ? `${dot}<path class="tick" d="M${x(i) - 2.6} ${TRACK_Y + 0.2}l1.9 1.9 3.4-3.9"/>` : dot
  }).join('')
  const labels = STORY.map((label, i) => `<text class="l ${kind(i)}" x="${x(i)}" y="${LABEL_Y}">${label}</text>`).join('')

  const source =
    `<svg xmlns="http://www.w3.org/2000/svg" width="${W}" height="${H}" viewBox="0 0 ${W} ${H}">` +
    `<style>path{fill:none;stroke-width:2;stroke-linecap:round}.on{stroke:${c}}.off{stroke:${n};opacity:.4}` +
    `.d{fill:${c}}.d.next{fill:none;stroke:${n};stroke-width:1.5}.ring{fill:none;stroke:${c};stroke-width:1.5;opacity:.45}` +
    `.tick{stroke:#fff;stroke-width:1.6;stroke-linejoin:round}` +
    `.l{font:10px ${FONT};text-anchor:middle;fill:${n}}.l.now{fill:${c};font-weight:700}</style>` +
    `${track}${dots}${labels}</svg>`
  return { source, alt }
}

const MW = 80
const MH = 14
/** The mini stepper's own size in CSS pixels: the height of a line of text, about ten characters wide. */
export const MINI_SIZE = { width: MW, height: MH } as const
const MINI_Y = MH / 2
const MINI_FIRST = 8
const MINI_STEP = (MW - 2 * MINI_FIRST) / (STORY.length - 1)

/**
 * The story as five dots and no labels, for a one-line row: the steps behind
 * filled, the current one larger with a ring, the rest hollow, on a track
 * coloured as far as the story has come. `index`, `color` and `alt` as
 * `storySvg` takes them.
 */
export function storyMini(index: number, color: string, alt: string): { source: string; alt: string } {
  const at = held(index)
  const c = paint(color)
  const n = STORY_COLOR.neutral!
  const x = (i: number) => MINI_FIRST + i * MINI_STEP
  const kind = (i: number) => (i < at ? 'done' : i === at ? 'now' : 'next')
  // The room a dot keeps clear of the track: the current dot's ring fits inside its own.
  const clear = (i: number) => (i === at ? 7.5 : 4.75)

  const track = STORY.slice(1)
    .map((_, i) => `<path class="${i < at ? 'on' : 'off'}" d="M${x(i) + clear(i)} ${MINI_Y}H${x(i + 1) - clear(i + 1)}"/>`)
    .join('')
  const dots = STORY.map((_, i) => {
    const k = kind(i)
    const dot = `<circle class="d ${k}" cx="${x(i)}" cy="${MINI_Y}" r="${k === 'now' ? 3.5 : k === 'done' ? 3 : 2.5}"/>`
    return k === 'now' ? `<circle class="ring" cx="${x(i)}" cy="${MINI_Y}" r="5.75"/>${dot}` : dot
  }).join('')

  const source =
    `<svg xmlns="http://www.w3.org/2000/svg" width="${MW}" height="${MH}" viewBox="0 0 ${MW} ${MH}">` +
    `<style>path{fill:none;stroke-width:1.5;stroke-linecap:round}.on{stroke:${c}}.off{stroke:${n};opacity:.4}` +
    `.d{fill:${c}}.d.next{fill:none;stroke:${n};stroke-width:1.25}.ring{fill:none;stroke:${c};stroke-width:1.25;opacity:.45}</style>` +
    `${track}${dots}</svg>`
  return { source, alt }
}
