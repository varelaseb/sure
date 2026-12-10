const CACHE_VERSION = 'v1';
const OFFLINE_ASSETS = [
  '/offline.html',
  '/logo-offline.svg'
];

// Install event - cache the offline page and assets
self.addEventListener('install', (event) => {
  event.waitUntil(
    caches.open(CACHE_VERSION).then((cache) => {
      return cache.addAll(OFFLINE_ASSETS);
    })
  );
  // Activate immediately
  self.skipWaiting();
});

// Activate event - clean up old caches
self.addEventListener('activate', (event) => {
  event.waitUntil(
    caches.keys().then((cacheNames) => {
      return Promise.all(
        cacheNames.map((cacheName) => {
          if (cacheName !== CACHE_VERSION) {
            return caches.delete(cacheName);
          }
        })
      );
    }).then(() => {
      // Take control of all pages immediately
      return self.clients.claim();
    })
  );
});

// Fetch event - serve offline page when network fails
self.addEventListener('fetch', (event) => {
  // Handle navigation requests (page loads)
  if (event.request.mode === 'navigate') {
    event.respondWith(
      fetch(event.request).catch((error) => {
        // Only show offline page for network errors
        if (error.name === 'TypeError' || !navigator.onLine) {
          return caches.match('/offline.html');
        }
        throw error;
      })
    );
  }
  // Handle offline assets (logo, etc.)
  else if (OFFLINE_ASSETS.some(asset => new URL(event.request.url).pathname === asset)) {
    event.respondWith(
      caches.match(event.request).then((response) => {
        return response || fetch(event.request);
      })
    );
  }
});

// Only links into Sure itself are accepted. Provider payloads never grant
// another origin permission to open or navigate a browser window.
function notificationPath(value) {
  if (typeof value !== "string") return "/insights";
  try {
    const url = new URL(value, self.location.origin);
    if (url.origin === self.location.origin) {
      return `${url.pathname}${url.search}${url.hash}`;
    }
  } catch {
    // A malformed destination opens the feed.
  }
  return "/insights";
}

// The daily notification carries a signed id; its press is reported so the
// send-hour trial can tell which hour gets opened more.
function reportOpened(token) {
  if (typeof token !== "string" || !token) return Promise.resolve();
  return fetch("/daily_notification_opens", {
    method: "POST",
    credentials: "omit",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ token }),
  }).catch(() => {});
}

self.addEventListener("push", (event) => {
  let payload = {};
  try {
    const data = event.data?.json();
    if (data && typeof data === "object") payload = data;
  } catch {
    // Even an empty or malformed push must display a visible notification.
  }

  event.waitUntil(
    self.registration.showNotification(typeof payload.title === "string" && payload.title ? payload.title : "Sure", {
      body: typeof payload.body === "string" ? payload.body : "",
      icon: "/android-chrome-192x192.png",
      tag: typeof payload.tag === "string" ? payload.tag : "sure-financial-alert",
      data: { path: notificationPath(payload.data?.path), opened: payload.data?.opened },
    }),
  );
});

self.addEventListener("notificationclick", (event) => {
  event.notification.close();
  const path = notificationPath(event.notification.data?.path);
  const destination = new URL(path, self.location.origin);

  const opening = self.clients.matchAll({ type: "window", includeUncontrolled: true }).then(async (windows) => {
    // Sure's open window goes to the page; a new one opens only without it.
    for (const client of windows) {
      const url = new URL(client.url);
      if (url.origin === destination.origin && "focus" in client) {
        if ("navigate" in client) {
          try {
            await client.navigate(destination.href);
          } catch {
            continue;
          }
        }
        return client.focus();
      }
    }
    return self.clients.openWindow(destination.href);
  });

  event.waitUntil(Promise.all([opening, reportOpened(event.notification.data?.opened)]));
});
