// Трекер здоровья: показывает напоминание «Как вы себя чувствуете?», даже когда трекер закрыт.
self.addEventListener('install', () => self.skipWaiting())
self.addEventListener('activate', (e) => e.waitUntil(self.clients.claim()))
self.addEventListener('push', (e) => {
  let d = {}
  try { d = e.data ? e.data.json() : {} } catch (_) {}
  e.waitUntil(self.registration.showNotification(d.title || 'Трекер здоровья', {
    body: d.body || '', tag: d.id || 'hh', icon: '/tracker/icon-192.png', badge: '/tracker/icon-192.png',
    data: { url: d.url || '/tracker/' },
  }))
})
self.addEventListener('notificationclick', (e) => {
  e.notification.close()
  const url = new URL((e.notification.data && e.notification.data.url) || '/tracker/', self.location.origin).href
  e.waitUntil(self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then((ws) => {
    for (const w of ws) if (w.url.includes('/tracker/') && 'focus' in w) { w.postMessage({ open: url }); return w.focus() }
    return self.clients.openWindow(url)
  }))
})
