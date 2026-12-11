import { Controller } from "@hotwired/stimulus";

const HISTORY_TRAIL_KEY = "__sureHistoryTrail";

function getTrailState() {
  if (!window[HISTORY_TRAIL_KEY]) {
    window[HISTORY_TRAIL_KEY] = {
      entries: [],
      index: -1,
      pendingAction: null,
    };
  }
  return window[HISTORY_TRAIL_KEY];
}

function currentEntryId() {
  return window.history.state?.turbo?.restorationIdentifier ?? null;
}

function currentLocationKey() {
  return `${window.location.pathname}${window.location.search}`;
}

function sameDestination(previousLocation, targetHref) {
  try {
    const prev = new URL(previousLocation, window.location.origin);
    const target = new URL(targetHref, window.location.href);
    if (prev.origin !== target.origin || prev.pathname !== target.pathname) {
      return false;
    }
    const prevDir = prev.searchParams.get("direction") || "chevron";
    const targetDir = target.searchParams.get("direction") || "chevron";
    return prevDir === targetDir;
  } catch {
    return false;
  }
}

function recordCurrentEntry() {
  const state = getTrailState();
  const id = currentEntryId();
  const location = currentLocationKey();

  if (id) {
    const existingIndex = state.entries.findIndex((entry) => entry.id === id);
    if (existingIndex !== -1) {
      state.index = existingIndex;
      state.entries[existingIndex].location = location;
      state.pendingAction = null;
      return;
    }
  }

  if (state.pendingAction === "replace" && state.index >= 0) {
    state.entries[state.index] = { id, location };
  } else if (
    state.index >= 0 &&
    state.entries[state.index].id === null &&
    id !== null &&
    state.entries[state.index].location === location
  ) {
    state.entries[state.index].id = id;
  } else if (
    state.index >= 0 &&
    state.entries[state.index].id === id &&
    state.entries[state.index].location === location
  ) {
    // Same entry already recorded.
  } else {
    state.entries = state.entries.slice(0, state.index + 1);
    state.entries.push({ id, location });
    state.index = state.entries.length - 1;
  }

  state.pendingAction = null;
}

function ensureHistoryTracking() {
  if (window.__sureHistoryTrailBound) return;
  window.__sureHistoryTrailBound = true;

  recordCurrentEntry();

  document.addEventListener("turbo:before-visit", () => {
    recordCurrentEntry();
  });

  document.addEventListener("turbo:visit", (event) => {
    const state = getTrailState();
    state.pendingAction = event.detail?.action ?? null;
  });

  document.addEventListener("turbo:load", () => {
    recordCurrentEntry();
  });

  window.addEventListener("popstate", () => {
    recordCurrentEntry();
  });
}

ensureHistoryTracking();

// Navigates back in browser history. A strict script-src CSP blocks
// `javascript:` URLs (they're treated as inline script, same as
// onclick="..."), so this replaces any `href="javascript:history.back()"`.
//
// When `expectedPath` is set, pops browser history only when the previous
// history entry matches the link's destination; otherwise lets the link
// navigate normally so direct deep links still land on that destination.
export default class extends Controller {
  static values = {
    expectedPath: String,
  };

  back(event) {
    if (
      event.defaultPrevented ||
      event.button > 0 ||
      event.metaKey ||
      event.ctrlKey ||
      event.shiftKey ||
      event.altKey
    ) {
      return;
    }

    if (!this.hasExpectedPathValue) {
      event.preventDefault();
      window.history.back();
      return;
    }

    if (this.#previousEntryMatchesTarget()) {
      event.preventDefault();
      window.history.back();
    }
  }

  #previousEntryMatchesTarget() {
    recordCurrentEntry();

    const targetHref =
      this.element.getAttribute("href") || this.expectedPathValue;

    const state = getTrailState();
    if (state.index > 0) {
      return sameDestination(
        state.entries[state.index - 1].location,
        targetHref,
      );
    }

    if (document.referrer) {
      return sameDestination(document.referrer, targetHref);
    }

    return false;
  }
}
