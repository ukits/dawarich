import * as maplibregl from "maplibre-gl"

export class HtmlLabelManager {
  constructor(map, options = {}) {
    this.map = map
    this.className = options.className || "map-html-label"
    this.anchor = options.anchor || "top"
    this.offset = options.offset || [0, 12]
    this.coordsFor = options.coordsFor || defaultCoordsFor
    this.idFor = options.idFor || defaultIdFor
    this.nameFor = options.nameFor || defaultNameFor
    this.importanceFor = options.importanceFor || defaultImportanceFor
    this.declutter = options.declutter === true
    this.visible = options.visible !== false
    this.markers = new Map()
    this._features = []
    this._filterFn = null
    this._opacityResolver = null
    this._hoverPinId = null
    this._declutterRaf = null
    this._onMapMove = null

    if (this.declutter) this._bindDeclutterEvents()
  }

  sync(features) {
    this._features = Array.isArray(features) ? features : []
    this._render()
  }

  setVisibility(visible) {
    this.visible = visible
    for (const marker of this.markers.values()) {
      this._applyVisibility(
        marker,
        visible && this._passesFilter(marker._feature),
      )
    }
    this._scheduleDeclutter()
  }

  setFilter(predicate) {
    this._filterFn = predicate
    for (const marker of this.markers.values()) {
      this._applyVisibility(
        marker,
        this.visible && this._passesFilter(marker._feature),
      )
    }
    this._scheduleDeclutter()
  }

  setOpacity(resolver) {
    this._opacityResolver = resolver
    for (const marker of this.markers.values()) {
      this._applyOpacity(marker)
    }
  }

  setOffset(offset) {
    this.offset = offset
    for (const marker of this.markers.values()) {
      marker.setOffset?.(offset)
    }
    this._scheduleDeclutter()
  }

  /**
   * Force one label visible and stacked above others regardless of
   * visits_count importance. Pass null to restore normal declutter.
   */
  setHoverPin(id) {
    const next = id == null ? null : id
    if (this._hoverPinId === next) return
    this._hoverPinId = next
    this._scheduleDeclutter()
  }

  clear() {
    this._unbindDeclutterEvents()
    if (this._declutterRaf != null) {
      cancelAnimationFrame(this._declutterRaf)
      this._declutterRaf = null
    }
    for (const marker of this.markers.values()) {
      marker.remove()
    }
    this.markers.clear()
    this._features = []
    this._filterFn = null
    this._opacityResolver = null
    this._hoverPinId = null
  }

  _bindDeclutterEvents() {
    if (!this.map || this._onMapMove) return
    this._onMapMove = () => this._scheduleDeclutter()
    this.map.on("move", this._onMapMove)
    this.map.on("zoom", this._onMapMove)
    this.map.on("resize", this._onMapMove)
  }

  _unbindDeclutterEvents() {
    if (!this.map || !this._onMapMove) return
    this.map.off("move", this._onMapMove)
    this.map.off("zoom", this._onMapMove)
    this.map.off("resize", this._onMapMove)
    this._onMapMove = null
  }

  _scheduleDeclutter() {
    if (!this.declutter) return
    if (this._declutterRaf != null) return
    this._declutterRaf = requestAnimationFrame(() => {
      this._declutterRaf = null
      this._declutter()
    })
  }

  _render() {
    const seenIds = new Set()
    for (const feature of this._features) {
      const name = this.nameFor(feature)
      if (name == null || name === "") continue

      const coords = this.coordsFor(feature)
      if (!coords || coords.length < 2) continue

      const id = this.idFor(feature)
      if (id == null) continue
      seenIds.add(id)

      let marker = this.markers.get(id)
      if (marker) {
        marker.setLngLat(coords)
        const el = marker.getElement()
        if (el.textContent !== name) el.textContent = name
      } else {
        marker = this._createMarker(coords, name)
        this.markers.set(id, marker)
      }
      marker._feature = feature
      this._applyVisibility(marker, this.visible && this._passesFilter(feature))
      this._applyOpacity(marker)
    }
    for (const [id, marker] of this.markers) {
      if (!seenIds.has(id)) {
        marker.remove()
        this.markers.delete(id)
      }
    }
    this._scheduleDeclutter()
  }

  _createMarker(coords, name) {
    const el = document.createElement("div")
    el.className = this.className
    el.textContent = name
    return new maplibregl.Marker({
      element: el,
      anchor: this.anchor,
      offset: this.offset,
    })
      .setLngLat(coords)
      .addTo(this.map)
  }

  _applyVisibility(marker, visible) {
    marker._baseVisible = Boolean(visible)
    const el = marker.getElement()
    el.style.display = visible ? "" : "none"
    if (!visible) {
      el.style.visibility = ""
      el.style.zIndex = ""
    }
  }

  _applyOpacity(marker) {
    const opacity = this._opacityResolver
      ? String(this._opacityResolver(marker._feature))
      : ""
    // MapLibre reapplies its own marker opacity on map movement.
    marker.setOpacity(opacity || 1)
    marker.getElement().style.opacity = opacity
  }

  _passesFilter(feature) {
    if (!this._filterFn || !feature) return true
    return Boolean(this._filterFn(feature))
  }

  _declutter() {
    if (!this.declutter) return

    const candidates = []
    for (const [id, marker] of this.markers) {
      if (!marker._baseVisible) continue
      const el = marker.getElement()
      // Measure while visible; hide afterward if it loses the overlap contest.
      el.style.display = ""
      el.style.visibility = "visible"
      candidates.push({
        id,
        marker,
        el,
        importance: Number(this.importanceFor(marker._feature)) || 0,
      })
    }

    candidates.sort((a, b) => {
      const aPinned = a.id === this._hoverPinId
      const bPinned = b.id === this._hoverPinId
      if (aPinned !== bPinned) return aPinned ? -1 : 1
      if (b.importance !== a.importance) return b.importance - a.importance
      // Stable tie-break: lower id wins.
      if (a.id < b.id) return -1
      if (a.id > b.id) return 1
      return 0
    })

    const kept = []
    for (const candidate of candidates) {
      const rect = candidate.el.getBoundingClientRect()
      const box = {
        left: rect.left,
        top: rect.top,
        right: rect.right,
        bottom: rect.bottom,
      }
      const pinned = candidate.id === this._hoverPinId
      const overlaps = kept.some((other) => boxesOverlap(box, other))
      const show = pinned || !overlaps
      candidate.el.style.visibility = show ? "visible" : "hidden"
      candidate.el.style.zIndex = pinned ? "10" : ""
      if (show) kept.push(box)
    }
  }
}

function boxesOverlap(a, b) {
  return !(
    a.right <= b.left ||
    a.left >= b.right ||
    a.bottom <= b.top ||
    a.top >= b.bottom
  )
}

function defaultCoordsFor(feature) {
  const props = feature?.properties || {}
  if (props.centerLng != null && props.centerLat != null) {
    return [props.centerLng, props.centerLat]
  }
  const geom = feature?.geometry
  if (geom?.type === "Point" && Array.isArray(geom.coordinates)) {
    return geom.coordinates
  }
  return null
}

function defaultIdFor(feature) {
  return feature?.properties?.id ?? null
}

function defaultNameFor(feature) {
  return feature?.properties?.name ?? null
}

function defaultImportanceFor(feature) {
  return Number(feature?.properties?.visits_count) || 0
}
