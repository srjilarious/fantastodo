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
//   q      quick add               /  search
//   g t    Today, g u Upcoming, g i Inbox
//   ?      show/hide help          Esc  close the item drawer
export const Shortcuts = {
  mounted() {
    this.selectedId = null
    this.pendingG = false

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

      if (this.pendingG) {
        this.pendingG = false
        const views = {t: "today", u: "upcoming", i: "inbox"}
        if (views[e.key]) {
          e.preventDefault()
          this.pushEvent("go", {to: views[e.key]})
        }
        return
      }

      switch (e.key) {
        case "g": this.pendingG = true; break
        case "/": {
          const input = document.getElementById("search-input")
          if (input) {
            e.preventDefault()
            input.focus()
            input.select()
          }
          break
        }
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

// Browser push setup on the settings page. The button asks for permission,
// subscribes through the service worker (/sw.js) with the server's VAPID
// key (data-vapid-key) and sends the subscription to the LiveView.
export const PushSetup = {
  mounted() {
    this.supported = "serviceWorker" in navigator && "PushManager" in window && "Notification" in window
    this.report()

    this.el.addEventListener("click", async e => {
      const action = e.target.closest("[data-push-action]")
      if (!action || !this.supported) return
      e.preventDefault()
      try {
        if (action.dataset.pushAction === "enable") await this.enable()
        if (action.dataset.pushAction === "disable") await this.disable()
        if (action.dataset.pushAction === "test") this.pushEvent("push_test", {})
      } catch (err) {
        this.pushEvent("push_error", {message: String(err && err.message || err)})
      }
      this.report()
    })
  },

  async registration() {
    return navigator.serviceWorker.register("/sw.js")
  },

  async enable() {
    const permission = await Notification.requestPermission()
    if (permission !== "granted") throw new Error("Notifications are blocked for this site in the browser.")
    const reg = await this.registration()
    await navigator.serviceWorker.ready
    const sub = await reg.pushManager.subscribe({
      userVisibleOnly: true,
      applicationServerKey: urlBase64ToUint8Array(this.el.dataset.vapidKey),
    })
    const json = sub.toJSON()
    this.pushEvent("push_subscribed", {
      endpoint: json.endpoint,
      p256dh: json.keys.p256dh,
      auth: json.keys.auth,
      user_agent: navigator.userAgent,
    })
  },

  async disable() {
    const reg = await navigator.serviceWorker.getRegistration("/sw.js")
    const sub = reg && await reg.pushManager.getSubscription()
    if (sub) {
      this.pushEvent("push_unsubscribed", {endpoint: sub.endpoint})
      await sub.unsubscribe()
    }
  },

  async report() {
    if (!this.supported) {
      this.pushEvent("push_state", {state: "unsupported"})
      return
    }
    const reg = await navigator.serviceWorker.getRegistration("/sw.js")
    const sub = reg && await reg.pushManager.getSubscription()
    const state = sub ? "subscribed" : (Notification.permission === "denied" ? "denied" : "off")
    this.pushEvent("push_state", {state, endpoint: sub ? sub.endpoint : null})
  },
}

function urlBase64ToUint8Array(base64) {
  const padding = "=".repeat((4 - base64.length % 4) % 4)
  const raw = atob((base64 + padding).replace(/-/g, "+").replace(/_/g, "/"))
  return Uint8Array.from(raw, c => c.charCodeAt(0))
}
