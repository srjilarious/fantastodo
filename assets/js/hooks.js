// LiveView hooks for the list page: status bubbles, drag reordering and
// keyboard shortcuts.
import Sortable from "sortablejs"

const LONG_PRESS_MS = 500

// A status bubble. A click moves to the next status right away (the server
// sends the next status in data-next-status and confirms with a re-render).
// Right-click, or a long press on touch screens, opens the status picker.
export const StatusBubble = {
  mounted() {
    this.longPressed = false
    this.timer = null

    this.el.addEventListener("click", e => {
      e.preventDefault()
      e.stopPropagation()
      if (this.longPressed) {
        this.longPressed = false
        return
      }
      const next = this.el.dataset.nextStatus
      this.el.dataset.status = next
      this.pushEvent("set_status", {id: this.el.dataset.itemId, status: next})
    })

    this.el.addEventListener("contextmenu", e => {
      e.preventDefault()
      this.openPicker()
    })

    this.el.addEventListener("pointerdown", e => {
      if (e.pointerType !== "touch") return
      this.timer = setTimeout(() => {
        this.longPressed = true
        this.openPicker()
      }, LONG_PRESS_MS)
    })
    const cancel = () => clearTimeout(this.timer)
    this.el.addEventListener("pointerup", cancel)
    this.el.addEventListener("pointerleave", cancel)
    this.el.addEventListener("pointercancel", cancel)
  },

  openPicker() {
    this.pushEvent("open_status_picker", {id: this.el.dataset.itemId})
  },
}

// Drag reordering. Put it on the container whose children have data-id.
//   data-group: Sortable group name; containers with the same group can
//               trade children (e.g. all item containers in a list)
//   data-event: the LiveView event to push on drop
// The event gets {id, before_id} (before_id is null when dropped last) plus
// the target container's data-list-id,
// data-section-id and data-parent-id.
export const Sortable_ = {
  mounted() {
    this.sortable = Sortable.create(this.el, {
      group: this.el.dataset.group,
      handle: this.el.dataset.handle || undefined,
      draggable: "[data-id]",
      animation: 150,
      delay: 150,
      delayOnTouchOnly: true,
      ghostClass: "opacity-40",
      onEnd: evt => {
        const to = evt.to
        // The next draggable sibling, so hidden rows don't throw off positions.
        let next = evt.item.nextElementSibling
        while (next && !next.dataset.id) next = next.nextElementSibling
        this.pushEvent(this.el.dataset.event, {
          id: evt.item.dataset.id,
          before_id: next ? next.dataset.id : null,
          list_id: to.dataset.listId || null,
          section_id: to.dataset.sectionId || null,
          parent_id: to.dataset.parentId || null,
        })
      },
    })
  },

  destroyed() {
    this.sortable && this.sortable.destroy()
  },
}

// Keyboard shortcuts for the list page:
//   j / k  move the selection     x  toggle the selected item
//   Enter  open the selected item  e  edit (same as Enter)
//   q      quick add               ?  show/hide help
//   Esc    close the item drawer
export const Shortcuts = {
  mounted() {
    this.selectedId = null

    this.onKey = e => {
      if (e.ctrlKey || e.metaKey || e.altKey) return
      const t = e.target
      const typing = t.closest("input, textarea, select, [contenteditable]")

      if (e.key === "Escape") {
        if (typing) {
          t.blur()
        } else {
          this.pushEvent("close_item", {})
        }
        return
      }
      if (typing) return

      switch (e.key) {
        case "j": this.move(1); break
        case "k": this.move(-1); break
        case "x": {
          const row = this.selectedRow()
          const bubble = row && row.querySelector("[data-bubble]")
          bubble && bubble.click()
          break
        }
        case "Enter":
        case "e": {
          const row = this.selectedRow()
          if (row) {
            e.preventDefault()
            this.pushEvent("open_item", {id: row.dataset.id})
          }
          break
        }
        case "q": {
          const input = document.getElementById("quick-add-input")
          if (input) {
            e.preventDefault()
            input.focus()
          }
          break
        }
        case "?": {
          const help = document.getElementById("shortcut-help")
          help && help.classList.toggle("hidden")
          break
        }
        default:
          return
      }
    }
    window.addEventListener("keydown", this.onKey)
  },

  updated() {
    this.highlight()
  },

  destroyed() {
    window.removeEventListener("keydown", this.onKey)
  },

  rows() {
    return Array.from(this.el.querySelectorAll("[data-row]"))
  },

  selectedRow() {
    return this.rows().find(r => r.dataset.id === this.selectedId)
  },

  move(delta) {
    const rows = this.rows()
    if (rows.length === 0) return
    const current = rows.findIndex(r => r.dataset.id === this.selectedId)
    const next = current === -1 ? (delta > 0 ? 0 : rows.length - 1) : Math.min(Math.max(current + delta, 0), rows.length - 1)
    this.selectedId = rows[next].dataset.id
    this.highlight()
    rows[next].scrollIntoView({block: "nearest"})
  },

  highlight() {
    this.rows().forEach(r => r.classList.toggle("row-selected", r.dataset.id === this.selectedId))
  },
}
