import { HtmlLabelManager } from "../utils/html_label_manager"
import {
  clampPlaceRadius,
  DEFAULT_PLACE_RADIUS,
  placeLabelOffset,
} from "../utils/place_size"
import { BaseLayer } from "./base_layer"

export class PlacesLayer extends BaseLayer {
  constructor(map, options = {}) {
    super(map, { id: "places", ...options })
    this.placeRadius = clampPlaceRadius(
      options.placeRadius ?? DEFAULT_PLACE_RADIUS,
    )
    this.labels = new HtmlLabelManager(map, {
      className: "map-html-label map-html-label--places",
      anchor: "top",
      offset: placeLabelOffset(this.placeRadius),
      visible: this.visible,
      // F33: Places-only HTML label declutter (Visits/Family stay unchanged).
      declutter: true,
      importanceFor: (feature) =>
        Number(feature?.properties?.visits_count) || 0,
    })
    this.labels.setOpacity((feature) =>
      feature.properties?.archived ? 0.5 : 1,
    )
    this.boundariesVisible = options.boundariesVisible === true
  }

  /**
   * F33: pin the hovered place's label above declutter rules.
   * Pass null on mouseleave to restore importance-based hiding.
   */
  setLabelHoverPin(id) {
    this.labels?.setHoverPin(id ?? null)
  }

  setPlaceRadius(radius) {
    this.placeRadius = clampPlaceRadius(radius)
    this.labels?.setOffset(placeLabelOffset(this.placeRadius))
    if (!this.map.getLayer?.(this.id)) return

    this.map.setPaintProperty(this.id, "circle-radius", this.placeRadius)
  }

  setBoundariesVisible(visible) {
    this.boundariesVisible = visible
    this.setVisibility(this.visible)
  }

  setVisibility(visible) {
    const boundaryIds = [`${this.id}-radius-fill`, `${this.id}-radius-outline`]
    this.getLayerIds().forEach((layerId) => {
      if (!this.map.getLayer(layerId)) return

      const shown =
        visible && (this.boundariesVisible || !boundaryIds.includes(layerId))
      this.map.setLayoutProperty(
        layerId,
        "visibility",
        shown ? "visible" : "none",
      )
    })
    this.labels?.setVisibility(visible)
  }

  getSourceConfig() {
    return {
      type: "geojson",
      data: this.data || {
        type: "FeatureCollection",
        features: [],
      },
    }
  }

  getLayerConfigs() {
    return [
      {
        id: `${this.id}-radius-fill`,
        type: "fill",
        source: this.sourceId,
        filter: ["==", ["get", "featureKind"], "boundary"],
        paint: {
          "fill-color": [
            "case",
            ["==", ["get", "archived"], true],
            "#94a3b8",
            ["coalesce", ["get", "color"], "#6366f1"],
          ],
          "fill-opacity": [
            "case",
            ["==", ["get", "archived"], true],
            0.04,
            0.1,
          ],
        },
      },
      {
        id: `${this.id}-radius-outline`,
        type: "line",
        source: this.sourceId,
        filter: ["==", ["get", "featureKind"], "boundary"],
        paint: {
          "line-color": [
            "case",
            ["==", ["get", "archived"], true],
            "#94a3b8",
            [
              "case",
              ["==", ["get", "geofence"], true],
              "#f59e0b",
              ["coalesce", ["get", "color"], "#6366f1"],
            ],
          ],
          "line-width": [
            "case",
            ["==", ["get", "archived"], true],
            2,
            ["case", ["==", ["get", "geofence"], true], 4, 2],
          ],
          "line-opacity": [
            "case",
            ["==", ["get", "archived"], true],
            0.3,
            ["case", ["==", ["get", "geofence"], true], 1, 0.65],
          ],
        },
      },

      // Place centers
      {
        id: this.id,
        type: "circle",
        source: this.sourceId,
        filter: ["==", ["get", "featureKind"], "center"],
        paint: {
          "circle-radius": this.placeRadius,
          "circle-color": [
            "case",
            ["==", ["get", "archived"], true],
            "#94a3b8",
            ["coalesce", ["get", "color"], "#6366f1"],
          ],
          "circle-stroke-width": 2,
          "circle-stroke-color": "#ffffff",
          "circle-stroke-opacity": [
            "case",
            ["==", ["get", "archived"], true],
            0.4,
            1,
          ],
          "circle-opacity": [
            "case",
            ["==", ["get", "archived"], true],
            0.4,
            0.85,
          ],
        },
      },
    ]
  }

  getLayerIds() {
    return [`${this.id}-radius-fill`, `${this.id}-radius-outline`, this.id]
  }

  add(data) {
    super.add(data)
    this.labels.sync(centerFeatures(data))
  }

  update(data) {
    super.update(data)
    this.labels.sync(centerFeatures(data))
  }

  remove() {
    this.labels.clear()
    super.remove()
  }
}

function centerFeatures(data) {
  return (data?.features || []).filter(
    (feature) => feature.properties?.featureKind === "center",
  )
}
