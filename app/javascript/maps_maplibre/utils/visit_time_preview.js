// Wall-clock preview for a visit edit. The map uses the unix window; nothing
// here writes the visit.

const CLOCK = /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})$/

export function visitTimePreview(startText, endText, timeZone) {
  const startUnix = parseVisitClock(startText, timeZone)
  const endUnix = parseVisitClock(endText, timeZone)
  if (startUnix == null || endUnix == null || endUnix < startUnix) return null
  return { startUnix, endUnix }
}

export function parseVisitClock(text, timeZone) {
  const match = CLOCK.exec(String(text ?? "").trim())
  if (!match || !timeZone) return null
  const [, year, month, day, hour, minute, second] = match
  const monthN = Number(month)
  const dayN = Number(day)
  const hourN = Number(hour)
  const minuteN = Number(minute)
  const secondN = Number(second)
  if (monthN < 1 || monthN > 12 || dayN < 1 || dayN > 31) return null
  if (hourN > 23 || minuteN > 59 || secondN > 59) return null

  const local = `${year}-${month}-${day}T${hour}:${minute}:${second}`
  const unixMs = zonedWallTimeToUtcMs(local, timeZone)
  const clock = `${year}-${month}-${day}T${hour}:${minute}:${second}`
  if (!Number.isFinite(unixMs) || formatVisitClock(unixMs, timeZone) !== clock)
    return null
  return unixMs / 1000
}

// A tile point stays when any part of its span overlaps the preview window.
export function pointInVisitWindow(timestamp, maxTimestamp, startUnix, endUnix) {
  if (timestamp == null || maxTimestamp == null) return false
  return timestamp <= endUnix && maxTimestamp >= startUnix
}

function zonedWallTimeToUtcMs(local, timeZone) {
  const asUtc = Date.parse(`${local}Z`)
  if (!Number.isFinite(asUtc)) return Number.NaN
  const shown = formatVisitClock(asUtc, timeZone)
  return asUtc - (Date.parse(`${shown}Z`) - asUtc)
}

function formatVisitClock(unixMs, timeZone) {
  const parts = new Intl.DateTimeFormat("en-CA", {
    timeZone,
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    hour: "2-digit",
    minute: "2-digit",
    second: "2-digit",
    hourCycle: "h23",
  }).formatToParts(new Date(unixMs))
  const get = (type) => parts.find((part) => part.type === type)?.value
  const hour = get("hour") === "24" ? "00" : get("hour")
  return `${get("year")}-${get("month")}-${get("day")}T${hour}:${get("minute")}:${get("second")}`
}
