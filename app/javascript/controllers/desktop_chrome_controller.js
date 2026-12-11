import { Controller } from "@hotwired/stimulus";

const DESKTOP_MEDIA_QUERY = "(min-width: 1024px)";

// Stashed across Turbo Drive visits while <main> owns #sidebar_chat on /chats,
// so the DOM never holds two #sidebar_chat frames at once.
let stashedChatFrame = null;

// Loads the desktop left rail, desktop account sidebar, and desktop right AI
// sidebar once per desktop session into data-turbo-permanent containers, keeping
// phone HTML responses lean without hidden desktop markup.
export default class extends Controller {
  static targets = ["left", "right"];
  static values = {
    url: String,
    key: String,
    chatKey: String,
  };

  #mediaQuery = null;
  #abortController = null;
  #onMediaChange = null;
  #onBeforeRender = null;
  #onRender = null;
  #onLoad = null;
  #onMorph = null;

  connect() {
    this.#mediaQuery = window.matchMedia(DESKTOP_MEDIA_QUERY);
    this.#onMediaChange = (event) => {
      if (event.matches) this.#ensureLoaded();
    };
    this.#onBeforeRender = (event) => this.#handleBeforeRender(event);
    this.#onRender = () => this.#syncState();
    this.#onLoad = () => {
      if (this.#mediaQuery.matches) this.#ensureLoaded();
    };
    this.#onMorph = () => {
      if (
        this.#mediaQuery.matches &&
        this.hasLeftTarget &&
        this.leftTarget.childElementCount > 0
      ) {
        this.#loadChrome({ reconcile: true });
      }
    };

    this.#mediaQuery.addEventListener("change", this.#onMediaChange);
    document.addEventListener("turbo:before-render", this.#onBeforeRender);
    document.addEventListener("turbo:render", this.#onRender);
    document.addEventListener("turbo:load", this.#onLoad);
    document.addEventListener("turbo:morph", this.#onMorph);

    if (this.#mediaQuery.matches && this.hasLeftTarget) {
      this.#ensureLoaded();
    }
  }

  leftTargetConnected() {
    if (this.#mediaQuery?.matches) {
      this.#ensureLoaded();
    }
  }

  rightTargetConnected() {
    if (this.#mediaQuery?.matches && this.hasLeftTarget) {
      this.#ensureLoaded();
    }
  }

  disconnect() {
    this.#abortController?.abort();
    this.#abortController = null;
    this.#mediaQuery?.removeEventListener("change", this.#onMediaChange);
    document.removeEventListener("turbo:before-render", this.#onBeforeRender);
    document.removeEventListener("turbo:render", this.#onRender);
    document.removeEventListener("turbo:load", this.#onLoad);
    document.removeEventListener("turbo:morph", this.#onMorph);
  }

  #ensureLoaded() {
    if (!this.hasLeftTarget) return;
    if (this.#isMountedForCurrentKey()) {
      this.#syncState();
      return;
    }

    const reconcile = this.leftTarget.childElementCount > 0;
    this.#loadChrome({ reconcile });
  }

  #isMountedForCurrentKey() {
    if (!this.hasLeftTarget || this.leftTarget.childElementCount === 0) {
      return false;
    }
    if (this.leftTarget.dataset.chromeKey !== this.keyValue) return false;
    if (this.hasRightTarget) {
      if (this.rightTarget.childElementCount === 0) return false;
      if (this.rightTarget.dataset.chatKey !== this.chatKeyValue) return false;
    }
    return true;
  }

  async #loadChrome({ reconcile }) {
    if (!this.urlValue) return;

    this.#abortController?.abort();
    const controller = new AbortController();
    this.#abortController = controller;

    const url = new URL(this.urlValue, window.location.origin);
    url.searchParams.set("path", window.location.pathname);

    try {
      const response = await fetch(url.toString(), {
        credentials: "same-origin",
        headers: {
          Accept: "text/html",
          "X-Requested-With": "XMLHttpRequest",
        },
        signal: controller.signal,
      });

      if (!response.ok || controller.signal.aborted) return;

      const html = await response.text();
      if (controller.signal.aborted || !this.element.isConnected) return;

      const doc = new DOMParser().parseFromString(html, "text/html");
      const leftSlot = doc.querySelector("[data-desktop-chrome-slot='left']");
      const rightSlot = doc.querySelector("[data-desktop-chrome-slot='right']");
      if (!leftSlot) return;

      this.#mountLeft(leftSlot, { reconcile });
      this.#mountRight(rightSlot, { reconcile });
      this.#syncState();
    } catch (error) {
      if (error.name !== "AbortError") {
        // Leave placeholders empty on transient network failures.
      }
    } finally {
      if (this.#abortController === controller) {
        this.#abortController = null;
      }
    }
  }

  #mountLeft(leftSlot, { reconcile }) {
    const fragment = document
      .createRange()
      .createContextualFragment(leftSlot.innerHTML);

    let openStates = null;
    let scrollTop = null;

    if (reconcile && this.leftTarget.childElementCount > 0) {
      const liveScroll = this.leftTarget.querySelector("#sidebar-scroll");
      if (liveScroll) {
        scrollTop = liveScroll.scrollTop;
        openStates = new Map();
        for (const group of liveScroll.querySelectorAll(
          "[data-group-key][id]",
        )) {
          const details = group.querySelector("details");
          if (details) openStates.set(group.id, details.open);
        }
      }

      const kept = [];
      for (const el of this.leftTarget.querySelectorAll(
        "[data-turbo-permanent][id]",
      )) {
        kept.push([el.id, el]);
      }

      for (const [id, liveEl] of kept) {
        const fresh = fragment.querySelector(`#${CSS.escape(id)}`);
        if (fresh) fresh.replaceWith(liveEl);
      }
    }

    this.leftTarget.replaceChildren(fragment);
    this.leftTarget.dataset.chromeKey = this.keyValue;

    if (openStates) {
      const newScroll = this.leftTarget.querySelector("#sidebar-scroll");
      if (newScroll) {
        for (const group of newScroll.querySelectorAll(
          "[data-group-key][id]",
        )) {
          const details = group.querySelector("details");
          if (details && openStates.has(group.id)) {
            details.open = openStates.get(group.id);
          }
        }
        if (typeof scrollTop === "number") newScroll.scrollTop = scrollTop;
      }
    }
  }

  #mountRight(rightSlot, { reconcile }) {
    if (!this.hasRightTarget) {
      stashedChatFrame = null;
      return;
    }

    if (!rightSlot) {
      stashedChatFrame = null;
      this.rightTarget.replaceChildren();
      delete this.rightTarget.dataset.chatKey;
      return;
    }

    const keepLiveRight =
      reconcile &&
      this.rightTarget.childElementCount > 0 &&
      this.rightTarget.dataset.chatKey === this.chatKeyValue;

    if (keepLiveRight) return;

    stashedChatFrame = null;
    const fragment = document
      .createRange()
      .createContextualFragment(rightSlot.innerHTML);
    this.rightTarget.replaceChildren(fragment);
    this.rightTarget.dataset.chatKey = this.chatKeyValue;
  }

  #handleBeforeRender(event) {
    if (!this.hasRightTarget) return;
    if (
      event.detail?.newBody?.querySelector("#main turbo-frame#sidebar_chat")
    ) {
      this.#detachSidebarChat();
    }
  }

  #syncState(pathname = window.location.pathname) {
    if (this.hasLeftTarget && this.leftTarget.childElementCount > 0) {
      this.#syncActiveNav(pathname);
      this.#syncActiveAccount(pathname);
    }
    if (this.hasRightTarget && this.rightTarget.childElementCount > 0) {
      this.#syncChatFrame(pathname);
    }
  }

  #syncActiveNav(pathname) {
    const nav = this.leftTarget.querySelector("nav");
    if (!nav) return;

    for (const link of nav.querySelectorAll(
      "a[data-nav-press-target='item']",
    )) {
      const href = new URL(link.getAttribute("href"), window.location.origin)
        .pathname;
      const extra = (link.dataset.navActivePaths || "")
        .split(/\s+/)
        .filter(Boolean);
      const paths = extra.length > 0 ? extra : [href];
      const active = paths.some(
        (path) =>
          pathname === path || (path !== "/" && pathname.startsWith(path)),
      );
      if (active) {
        link.setAttribute("aria-current", "page");
      } else {
        link.removeAttribute("aria-current");
      }
    }
  }

  #syncActiveAccount(pathname) {
    const scroll = this.leftTarget.querySelector("#sidebar-scroll");
    if (!scroll) return;

    const match = pathname.match(/^\/accounts\/([\w-]+)/);
    const activeHref = match ? `/accounts/${match[1]}` : null;

    for (const link of scroll.querySelectorAll("a[href^='/accounts/']")) {
      const href = new URL(link.getAttribute("href"), window.location.origin)
        .pathname;
      const isActive = activeHref !== null && href === activeHref;
      if (isActive) {
        link.setAttribute("data-active-account", "true");
        link.classList.add("bg-container");
        link.classList.remove("hover:bg-surface-hover");
        const details = link.closest("details");
        if (details) details.open = true;
      } else if (link.hasAttribute("data-active-account")) {
        link.removeAttribute("data-active-account");
        link.classList.remove("bg-container");
        link.classList.add("hover:bg-surface-hover");
      }
    }
  }

  #syncChatFrame(pathname) {
    const mainHasChat = Boolean(
      document.querySelector("#main turbo-frame#sidebar_chat"),
    );
    if (mainHasChat || /^\/chats(\/|$)/.test(pathname)) {
      this.#detachSidebarChat();
    } else {
      this.#restoreSidebarChat();
    }
  }

  #detachSidebarChat() {
    if (!this.hasRightTarget) return;
    const frame = this.rightTarget.querySelector("turbo-frame#sidebar_chat");
    if (frame) {
      stashedChatFrame = frame;
      frame.remove();
    }
  }

  #restoreSidebarChat() {
    if (!this.hasRightTarget) return;
    const slot = this.rightTarget.querySelector(
      "[data-desktop-chrome-chat-slot]",
    );
    if (!slot || slot.querySelector("turbo-frame#sidebar_chat")) return;

    if (stashedChatFrame) {
      slot.replaceChildren(stashedChatFrame);
      stashedChatFrame = null;
    } else if (slot.dataset.chatSrc) {
      const frame = document.createElement("turbo-frame");
      frame.id = "sidebar_chat";
      frame.setAttribute("src", slot.dataset.chatSrc);
      frame.setAttribute("loading", "lazy");
      frame.className = "h-full";
      slot.replaceChildren(frame);
    }
  }
}
