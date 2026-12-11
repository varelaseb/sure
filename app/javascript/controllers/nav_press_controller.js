import { Controller } from "@hotwired/stimulus";

const DEFAULT_PREFETCH_TTL_MS = 10_000;
const SLOW_CONNECTIONS = new Set(["2g", "slow-2g"]);
const prefetchedRequests = new Map();
let prefetchListenersBound = false;

function prefetchEnabled() {
  const meta = document.querySelector('meta[name="turbo-prefetch"]');
  return meta?.content !== "false";
}

function prefetchTtlMs() {
  const meta = document.querySelector('meta[name="turbo-prefetch-cache-time"]');
  return Number(meta?.content) || DEFAULT_PREFETCH_TTL_MS;
}

function canIdleWarm() {
  if (document.visibilityState === "hidden") return false;
  if (document.documentElement.hasAttribute("data-turbo-preview")) return false;
  if (!window.matchMedia("(max-width: 1023px)").matches) return false;

  const connection = navigator.connection;
  if (connection?.saveData) return false;
  if (
    connection?.effectiveType &&
    SLOW_CONNECTIONS.has(connection.effectiveType)
  )
    return false;

  return true;
}

function warmUrl(href) {
  if (!href || !prefetchEnabled()) return;

  let url;
  try {
    url = new URL(href, document.baseURI);
  } catch {
    return;
  }

  if (url.origin !== window.location.origin) return;
  if (!["http:", "https:"].includes(url.protocol)) return;
  if (
    url.pathname === window.location.pathname &&
    url.search === window.location.search
  ) {
    return;
  }

  const now = Date.now();
  const existing = prefetchedRequests.get(url.href);
  if (existing && existing.expire > now) return;

  const abortController = new AbortController();
  const entry = {
    abortController,
    response: null,
    settled: false,
    expire: now + prefetchTtlMs(),
  };

  const responsePromise = fetch(url.href, {
    credentials: "same-origin",
    redirect: "follow",
    signal: abortController.signal,
    headers: {
      Accept: "text/html, application/xhtml+xml",
      "X-Sec-Purpose": "prefetch",
    },
  }).then(
    (response) => {
      if (!response.ok || response.redirected) {
        if (prefetchedRequests.get(url.href) === entry) {
          prefetchedRequests.delete(url.href);
        }
      } else {
        entry.settled = true;
      }
      return response;
    },
    (error) => {
      if (prefetchedRequests.get(url.href) === entry) {
        prefetchedRequests.delete(url.href);
      }
      throw error;
    },
  );

  responsePromise.catch(() => {});
  entry.response = responsePromise;
  prefetchedRequests.set(url.href, entry);
}

function abortError() {
  return new DOMException("The operation was aborted.", "AbortError");
}

function withAbortSignal(promise, signal, onAbort) {
  if (!signal) return promise;
  if (signal.aborted) {
    onAbort?.();
    return Promise.reject(abortError());
  }

  return new Promise((resolve, reject) => {
    const handleAbort = () => {
      onAbort?.();
      reject(abortError());
    };

    signal.addEventListener("abort", handleAbort, { once: true });
    promise.then(
      (value) => {
        signal.removeEventListener("abort", handleAbort);
        resolve(value);
      },
      (error) => {
        signal.removeEventListener("abort", handleAbort);
        reject(error);
      },
    );
  });
}

function consumePrefetchedRequest(event) {
  if (event.detail?.fetchRequest) return;
  if (event.target?.tagName === "FORM") return;

  const options = event.detail?.fetchOptions;
  if (options?.method && options.method.toUpperCase() !== "GET") return;
  if (options?.headers?.["Turbo-Frame"]) return;

  const url = event.detail?.url?.href;
  if (!url) return;

  const entry = prefetchedRequests.get(url);
  if (!entry) return;

  prefetchedRequests.delete(url);
  if (entry.expire <= Date.now()) return;

  const response = withAbortSignal(entry.response, options?.signal, () => {
    entry.abortController.abort();
  });

  event.detail.fetchRequest = { response };
  if (entry.settled) {
    window.__sureSettledPrefetchUrl = url;
  }
}

function clearPrefetchCache() {
  for (const entry of prefetchedRequests.values()) {
    entry.abortController.abort();
  }
  prefetchedRequests.clear();
  window.__sureSettledPrefetchUrl = null;
}

function bindPrefetchListeners() {
  if (prefetchListenersBound) return;
  prefetchListenersBound = true;
  document.addEventListener(
    "turbo:before-fetch-request",
    consumePrefetchedRequest,
  );
  document.addEventListener("turbo:submit-start", clearPrefetchCache);
}

// Marks a pressed nav item as the current page the moment it is pressed, as
// the page it opens will mark it, so a tap shows before that page arrives
// (docs/specs/navigation.spec.html#bar-press). Each item styles itself off
// aria-current, so moving that attribute is the whole mark.
//
// On the phone bottom bar, also warms tabs on touchstart/pointerdown and warms
// sibling tabs while idle (respecting saveData and 2g/slow-2g) so tab switches
// answer within one second (#loading-speed-prefetch, #bar-fast).
export default class extends Controller {
  static targets = ["item"];

  connect() {
    this.restore = this.restore.bind(this);
    document.addEventListener("turbo:before-cache", this.restore);
    document.addEventListener("turbo:fetch-request-error", this.restore);

    if (this.isPhoneBar) {
      bindPrefetchListeners();
      this.handlePointerWarm = this.handlePointerWarm.bind(this);
      this.element.addEventListener("touchstart", this.handlePointerWarm, {
        passive: true,
      });
      this.element.addEventListener("pointerdown", this.handlePointerWarm, {
        passive: true,
      });
      this.scheduleIdleWarm();
    }
  }

  disconnect() {
    document.removeEventListener("turbo:before-cache", this.restore);
    document.removeEventListener("turbo:fetch-request-error", this.restore);

    if (this.handlePointerWarm) {
      this.element.removeEventListener("touchstart", this.handlePointerWarm, {
        passive: true,
      });
      this.element.removeEventListener("pointerdown", this.handlePointerWarm, {
        passive: true,
      });
      this.handlePointerWarm = null;
    }

    this.cancelIdleWarm();
  }

  get isPhoneBar() {
    return this.element.dataset.viewportTarget === "bottomNav";
  }

  press(event) {
    if (event.defaultPrevented || event.button > 0) return;
    if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey)
      return;

    this.rendered ??= this.itemTargets.map((item) =>
      item.getAttribute("aria-current"),
    );
    for (const item of this.itemTargets) {
      if (item === event.currentTarget)
        item.setAttribute("aria-current", "page");
      else item.removeAttribute("aria-current");
    }
  }

  handlePointerWarm(event) {
    if (event.type === "pointerdown" && event.button > 0) return;

    const link = event.target.closest?.("a[href]");
    if (!link || !this.element.contains(link)) return;
    if (link.dataset.turboPrefetch === "false") return;

    warmUrl(link.href);
  }

  scheduleIdleWarm() {
    if (!canIdleWarm()) return;

    const run = () => {
      this.idleHandle = null;
      this.idleTimer = null;
      if (!canIdleWarm()) return;

      for (const item of this.itemTargets) {
        if (item.dataset.turboPrefetch === "false") continue;
        warmUrl(item.href);
      }
    };

    if (typeof window.requestIdleCallback === "function") {
      this.idleHandle = window.requestIdleCallback(run, { timeout: 2000 });
    } else {
      this.idleTimer = window.setTimeout(run, 300);
    }
  }

  cancelIdleWarm() {
    if (
      this.idleHandle != null &&
      typeof window.cancelIdleCallback === "function"
    ) {
      window.cancelIdleCallback(this.idleHandle);
      this.idleHandle = null;
    }
    if (this.idleTimer != null) {
      window.clearTimeout(this.idleTimer);
      this.idleTimer = null;
    }
  }

  // The page left behind is cached as rendered, so Back shows its own item marked.
  restore() {
    if (!this.rendered) return;
    this.itemTargets.forEach((item, i) => {
      const current = this.rendered[i];
      if (current) item.setAttribute("aria-current", current);
      else item.removeAttribute("aria-current");
    });
    this.rendered = null;
  }
}
