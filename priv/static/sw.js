// Fantastodo service worker: shows push notifications (reminders, shares,
// assignments) and opens the item when one is clicked.
self.addEventListener("push", event => {
  let data = {}
  try {
    data = event.data ? event.data.json() : {}
  } catch (_e) {
    data = {title: event.data ? event.data.text() : "Fantastodo"}
  }

  event.waitUntil(
    self.registration.showNotification(data.title || "Fantastodo", {
      body: data.body || "",
      tag: data.tag,
      data: {url: data.url || "/"},
      icon: "/images/icon-192.png",
      badge: "/images/icon-192.png",
    })
  )
})

self.addEventListener("notificationclick", event => {
  event.notification.close()
  const url = new URL(event.notification.data.url || "/", self.location.origin).href

  event.waitUntil(
    clients.matchAll({type: "window", includeUncontrolled: true}).then(windows => {
      const open = windows.find(w => w.url.startsWith(self.location.origin))
      if (open) {
        open.navigate(url)
        return open.focus()
      }
      return clients.openWindow(url)
    })
  )
})
