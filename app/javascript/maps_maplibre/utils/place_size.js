// Mirrors Users::SafeSettings#place_radius (default 10, clamped to 2..12).
// 10 is the radius PlacesLayer used before this setting existed.
// VisitsLayer circles were 12; the same value now sizes both circles.
export const DEFAULT_PLACE_RADIUS = 10
export const MIN_PLACE_RADIUS = 2
export const MAX_PLACE_RADIUS = 12

const PLACE_LABEL_OFFSET_Y = 14
const VISIT_CIRCLE_RADIUS_BEFORE_SETTING = 12
const VISIT_LABEL_OFFSET_Y = 16

export function clampPlaceRadius(value) {
  const parsed = parseInt(value, 10)
  if (Number.isNaN(parsed)) return DEFAULT_PLACE_RADIUS
  return Math.min(MAX_PLACE_RADIUS, Math.max(MIN_PLACE_RADIUS, parsed))
}

// The gap between the circle edge and the name changes 0.5px per 1px of radius,
// so the label offset from the center moves 1.5px: the edge already moved 1px.
function labelOffset(radius, baselineRadius, baselineOffset) {
  const clamped = clampPlaceRadius(radius)
  return [0, baselineOffset + 1.5 * (clamped - baselineRadius)]
}

export function placeLabelOffset(radius) {
  return labelOffset(radius, DEFAULT_PLACE_RADIUS, PLACE_LABEL_OFFSET_Y)
}

export function visitLabelOffset(radius) {
  return labelOffset(
    radius,
    VISIT_CIRCLE_RADIUS_BEFORE_SETTING,
    VISIT_LABEL_OFFSET_Y,
  )
}

export function applyPlaceSize(layerManager, radius) {
  const clamped = clampPlaceRadius(radius)
  layerManager?.getLayer("places")?.setPlaceRadius?.(clamped)
  layerManager?.getLayer("visits")?.setPlaceRadius?.(clamped)
}
