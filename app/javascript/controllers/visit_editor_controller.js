import { visitTimePreview } from "maps_maplibre/utils/visit_time_preview"
import BaseController from "./base_controller"

// Toggles a visit row's inline editor (rename / re-attach place / times / delete).
// The place search opens together with the panel so nearby candidates are
// visible without another click. Start and end preview map points and are
// submitted with Save so the server stores the clock (F30).
export default class extends BaseController {
  static targets = ["panel", "button", "startTime", "endTime"]

  toggle(event) {
    event?.stopPropagation()
    const hidden = this.panelTarget.classList.toggle("hidden")
    if (this.hasButtonTarget)
      this.buttonTarget.setAttribute("aria-expanded", String(!hidden))
    this.syncPlaceSearch(!hidden)
    if (hidden) this.clearTimePreview()
    else this.previewTimes()
  }

  disconnect() {
    this.clearTimePreview()
  }

  previewTimes() {
    if (!this.hasStartTimeTarget || !this.hasEndTimeTarget) return
    const preview = visitTimePreview(
      this.startTimeTarget.value,
      this.endTimeTarget.value,
      this.element.getAttribute("data-visit-editor-timezone-value"),
    )
    if (!preview) return
    document.dispatchEvent(
      new CustomEvent("visit-editor:time-preview", {
        detail: { visitId: this.element.dataset.visitId, ...preview },
      }),
    )
  }

  clearTimePreview() {
    document.dispatchEvent(
      new CustomEvent("visit-editor:time-preview-clear", {
        detail: { visitId: this.element.dataset.visitId },
      }),
    )
  }

  syncPlaceSearch(opened) {
    const search = this.application.getControllerForElementAndIdentifier(
      this.element,
      "visit-place-search",
    )
    if (!search || opened === search.isOpen) return
    search.toggle()
  }
}
