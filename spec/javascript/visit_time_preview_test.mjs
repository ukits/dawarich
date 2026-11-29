import assert from "node:assert/strict"
import { readFile } from "node:fs/promises"
import path from "node:path"
import test from "node:test"
import { fileURLToPath } from "node:url"
import vm from "node:vm"

const currentDir = path.dirname(fileURLToPath(import.meta.url))
const source = await readFile(
  path.resolve(
    currentDir,
    "../../app/javascript/maps_maplibre/utils/visit_time_preview.js",
  ),
  "utf8",
)
const context = { Date, Intl, Number, String }
vm.createContext(context)
vm.runInContext(
  source
    .replace(/^export function /gm, "function ")
    .concat(
      "\nglobalThis.parseVisitClock = parseVisitClock",
      "\nglobalThis.visitTimePreview = visitTimePreview",
      "\nglobalThis.pointInVisitWindow = pointInVisitWindow\n",
    ),
  context,
)

test("a clock with seconds converts in the account timezone", () => {
  const unix = context.parseVisitClock("2026-11-29T12:00:05", "Asia/Seoul")
  assert.equal(unix, Date.parse("2026-11-29T03:00:05Z") / 1000)
  assert.equal(context.parseVisitClock("2026-11-29T12:00", "Asia/Seoul"), null)
})

test("widening the window shows a point and narrowing removes it", () => {
  const start = context.parseVisitClock("2026-11-29T12:00:00", "UTC")
  const end = context.parseVisitClock("2026-11-29T12:00:10", "UTC")
  const inside = context.parseVisitClock("2026-11-29T12:00:05", "UTC")
  const later = context.parseVisitClock("2026-11-29T12:00:11", "UTC")

  assert.equal(context.pointInVisitWindow(inside, inside, start, end), true)
  assert.equal(context.pointInVisitWindow(later, later, start, end), false)

  const wider = context.parseVisitClock("2026-11-29T12:00:20", "UTC")
  assert.equal(context.pointInVisitWindow(later, later, start, wider), true)

  const narrower = context.parseVisitClock("2026-11-29T12:00:04", "UTC")
  assert.equal(
    context.pointInVisitWindow(inside, inside, start, narrower),
    false,
  )
  assert.equal(
    context.visitTimePreview(
      "2026-11-29T12:00:05",
      "2026-11-29T12:00:04",
      "UTC",
    ),
    null,
  )
})
