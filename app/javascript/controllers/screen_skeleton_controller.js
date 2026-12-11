import { Controller } from "@hotwired/stimulus";

// Swaps <main id="main"> to the target screen's DS::Skeleton template on
// uncached Turbo Drive navigations to the 5 main screens
// (docs/specs/navigation.spec.html#bar-press-skeleton, #loading-skeleton-rule).
// Revisits with a cached Turbo snapshot keep the cached preview untouched, and
// turbo:before-cache restores the original <main> so a skeleton is never cached.
export default class extends Controller {
  static targets = ["template"];

  connect() {
    this.savedNodes = null;
    this.savedScrollTop = 0;

    this.handleVisit = this.handleVisit.bind(this);
    this.handleBeforeCache = this.handleBeforeCache.bind(this);
    this.handleRender = this.handleRender.bind(this);
    this.handleFetchError = this.handleFetchError.bind(this);

    document.addEventListener("turbo:visit", this.handleVisit);
    document.addEventListener("turbo:before-cache", this.handleBeforeCache);
    document.addEventListener("turbo:render", this.handleRender);
    document.addEventListener(
      "turbo:fetch-request-error",
      this.handleFetchError,
    );
  }

  disconnect() {
    document.removeEventListener("turbo:visit", this.handleVisit);
    document.removeEventListener("turbo:before-cache", this.handleBeforeCache);
    document.removeEventListener("turbo:render", this.handleRender);
    document.removeEventListener(
      "turbo:fetch-request-error",
      this.handleFetchError,
    );
    this.savedNodes = null;
    this.savedScrollTop = 0;
  }

  handleVisit(event) {
    const urlString = event.detail?.url;
    if (!urlString) return;

    let targetUrl;
    try {
      targetUrl = new URL(urlString, document.baseURI);
    } catch {
      return;
    }

    const settledUrl = window.__sureSettledPrefetchUrl;
    window.__sureSettledPrefetchUrl = null;
    if (settledUrl && settledUrl === targetUrl.href) return;

    if (targetUrl.origin !== window.location.origin) return;

    const visit = window.Turbo?.session?.navigator?.currentVisit;
    if (visit?.hasPreloadedResponse?.()) return;
    if (visit?.isSamePage || visit?.willRender === false) return;

    if (
      targetUrl.pathname === window.location.pathname &&
      targetUrl.search === window.location.search
    ) {
      return;
    }

    if (this.hasCachedSnapshot(targetUrl, visit)) return;

    const screen = this.screenForPathname(targetUrl.pathname);
    if (!screen) {
      this.restore();
      return;
    }

    const template = this.templateTargets.find(
      (node) => node.dataset.screen === screen,
    );
    if (!template) return;

    this.show(screen, template);
  }

  handleBeforeCache() {
    this.restore();
  }

  handleRender() {
    this.savedNodes = null;
    this.savedScrollTop = 0;
  }

  handleFetchError() {
    this.restore();
  }

  hasCachedSnapshot(url, visit) {
    if (
      visit?.location?.href === url.href &&
      typeof visit.hasCachedSnapshot === "function"
    ) {
      return visit.hasCachedSnapshot();
    }

    const snapshot = window.Turbo?.session?.view?.snapshotCache?.read?.(url);
    return Boolean(snapshot?.isPreviewable);
  }

  screenForPathname(pathname) {
    const normalized = pathname.replace(/\/+$/, "") || "/";
    if (normalized === "/") return "home";
    if (normalized === "/goals") return "goals";
    if (normalized === "/transactions") return "transactions";
    if (
      normalized === "/chats" ||
      (/^\/chats\/[^/]+$/.test(normalized) && normalized !== "/chats/new")
    ) {
      return "assistant";
    }
    if (normalized === "/budgets" || /^\/budgets\/[^/]+$/.test(normalized)) {
      return "budgets";
    }
    return null;
  }

  show(screen, template) {
    const main = document.getElementById("main");
    const container = document.getElementById("main-content") || main;
    if (!container) return;

    if (!this.savedNodes) {
      this.savedScrollTop = main ? main.scrollTop : 0;
      this.savedNodes = document.createDocumentFragment();
      while (container.firstChild) {
        this.savedNodes.append(container.firstChild);
      }
    }

    const wrapper = document.createElement("div");
    wrapper.dataset.screenSkeletonActive = screen;
    wrapper.setAttribute("role", "status");
    wrapper.setAttribute("aria-busy", "true");
    wrapper.append(template.content.cloneNode(true));

    container.replaceChildren(wrapper);
    if (main) main.scrollTop = 0;
  }

  restore() {
    if (!this.savedNodes) return;

    const main = document.getElementById("main");
    const container = document.getElementById("main-content") || main;
    if (container) {
      container.replaceChildren(this.savedNodes);
      if (main) main.scrollTop = this.savedScrollTop;
    }

    this.savedNodes = null;
    this.savedScrollTop = 0;
  }
}
