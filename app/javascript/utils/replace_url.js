const HISTORY_TRAIL_KEY = "__sureHistoryTrail";
const HISTORY_TRAIL_STORAGE_KEY = "sure:historyTrail";

function currentEntryId() {
  return (
    Turbo.session?.history?.restorationIdentifier ??
    window.history.state?.turbo?.restorationIdentifier ??
    null
  );
}

function currentEntryIndex() {
  return (
    window.history.state?.turbo?.restorationIndex ??
    Turbo.session?.history?.currentIndex ??
    null
  );
}

function locationKey(url) {
  return `${url.pathname}${url.search}`;
}

function currentLocationKey() {
  return `${window.location.pathname}${window.location.search}`;
}

function normalizePathname(pathname) {
  return pathname.replace(/\/+$/, "") || "/";
}

function sameDestination(previousLocation, targetHref) {
  try {
    const prev = new URL(previousLocation, window.location.origin);
    const target = new URL(targetHref, window.location.href);
    return (
      prev.origin === target.origin &&
      normalizePathname(prev.pathname) === normalizePathname(target.pathname)
    );
  } catch {
    return false;
  }
}

function readStoredTrail() {
  try {
    const raw = window.sessionStorage?.getItem(HISTORY_TRAIL_STORAGE_KEY);
    if (!raw) return null;
    const parsed = JSON.parse(raw);
    if (!Array.isArray(parsed?.entries) || typeof parsed?.index !== "number") {
      return null;
    }
    return parsed;
  } catch {
    return null;
  }
}

function persistTrailState(state) {
  try {
    window.sessionStorage?.setItem(
      HISTORY_TRAIL_STORAGE_KEY,
      JSON.stringify({ entries: state.entries, index: state.index }),
    );
  } catch {
    // Ignore storage failures (private mode / quota).
  }
}

function findReloadMatchIndex(
  entries,
  preferredIndex,
  restorationIndex,
  location,
) {
  if (typeof restorationIndex !== "number") return -1;

  const matches = (entry) =>
    entry &&
    entry.restorationIndex === restorationIndex &&
    sameDestination(entry.location, location);

  if (
    preferredIndex >= 0 &&
    preferredIndex < entries.length &&
    matches(entries[preferredIndex])
  ) {
    return preferredIndex;
  }

  return entries.findIndex(matches);
}

function hydrateTrailState() {
  const id = currentEntryId();
  const restorationIndex = currentEntryIndex();
  const location = currentLocationKey();
  const stored = readStoredTrail();

  if (stored) {
    const matchIndex = findReloadMatchIndex(
      stored.entries,
      stored.index,
      restorationIndex,
      location,
    );
    if (matchIndex !== -1) {
      const entries = stored.entries.map((entry) => ({ ...entry }));
      entries[matchIndex] = {
        ...entries[matchIndex],
        id,
        restorationIndex,
        location,
      };
      const state = {
        entries,
        index: matchIndex,
        pendingAction: null,
        lastNavigationAction: "load",
      };
      persistTrailState(state);
      return state;
    }
  }

  const referrer = document.referrer || null;
  const state = {
    entries: [{ id, restorationIndex, location, referrer }],
    index: 0,
    pendingAction: null,
    lastNavigationAction: "load",
  };
  persistTrailState(state);
  return state;
}

function getTrailState() {
  if (!window[HISTORY_TRAIL_KEY]) {
    window[HISTORY_TRAIL_KEY] = hydrateTrailState();
  }
  return window[HISTORY_TRAIL_KEY];
}

function recordCurrentEntry() {
  const state = getTrailState();
  const id = currentEntryId();
  const restorationIndex = currentEntryIndex();
  const location = currentLocationKey();

  if (id) {
    const existingIndex = state.entries.findIndex((entry) => entry.id === id);
    if (existingIndex !== -1) {
      state.index = existingIndex;
      state.entries[existingIndex] = {
        ...state.entries[existingIndex],
        restorationIndex,
        location,
      };
      state.pendingAction = null;
      persistTrailState(state);
      return;
    }
  }

  if (state.pendingAction === "replace" && state.index >= 0) {
    state.entries[state.index] = { id, restorationIndex, location };
  } else if (
    state.index >= 0 &&
    state.entries[state.index].id === null &&
    id !== null &&
    state.entries[state.index].location === location
  ) {
    state.entries[state.index] = {
      ...state.entries[state.index],
      id,
      restorationIndex,
    };
  } else if (
    state.index >= 0 &&
    state.entries[state.index].id === id &&
    state.entries[state.index].location === location
  ) {
    // Same entry already recorded.
    state.pendingAction = null;
    return;
  } else {
    state.entries = state.entries.slice(0, state.index + 1);
    state.entries.push({ id, restorationIndex, location });
    state.index = state.entries.length - 1;
  }

  state.pendingAction = null;
  persistTrailState(state);
}

export function previousHistoryMatches(targetHref) {
  recordCurrentEntry();

  const state = getTrailState();
  if (state.index > 0) {
    return sameDestination(state.entries[state.index - 1].location, targetHref);
  }

  const referrer = state.entries[0]?.referrer || document.referrer;
  if (referrer) {
    return sameDestination(referrer, targetHref);
  }

  return false;
}

// Ensures `parentUrl` sits immediately beneath the current entry in Turbo's
// history stack on direct entry (e.g. Home -> "To review" -> /chats/:id, or
// a direct URL to /chats/:id). Skips restoration visits so Back from a page
// linked inside the current view restores cleanly without re-seeding.
export function seedParentHistory(parentUrl) {
  if (!parentUrl) return false;
  if (document.documentElement.hasAttribute("data-turbo-preview")) {
    return false;
  }

  recordCurrentEntry();
  const state = getTrailState();
  if (state.lastNavigationAction === "restore") return false;
  if (previousHistoryMatches(parentUrl)) return false;

  const currentLocation = new URL(window.location.href);
  const parentLocation = new URL(parentUrl, window.location.href);
  if (sameDestination(currentLocation.href, parentLocation.href)) {
    return false;
  }

  const { session } = Turbo;
  if (!session?.history?.started || !session?.view) return false;

  const currentId = session.history.restorationIdentifier;
  session.history.replace(parentLocation);
  const parentId = session.history.restorationIdentifier;
  const parentIndex = currentEntryIndex();

  session.history.push(currentLocation, currentId);
  const nextCurrentIndex = currentEntryIndex();
  session.view.lastRenderedLocation = currentLocation;

  state.entries.splice(
    state.index,
    1,
    {
      id: parentId,
      restorationIndex: parentIndex,
      location: locationKey(parentLocation),
    },
    {
      id: currentId,
      restorationIndex: nextCurrentIndex,
      location: locationKey(currentLocation),
    },
  );
  state.index += 1;
  persistTrailState(state);

  return true;
}

function seedRequestedParent() {
  const trigger = document.querySelector(
    "[data-history-back-seed-parent-value='true'][data-history-back-expected-path-value]",
  );
  if (!trigger) return;
  seedParentHistory(trigger.dataset.historyBackExpectedPathValue);
}

export function startHistoryTracking() {
  if (window.__sureHistoryTrailBound) return;
  window.__sureHistoryTrailBound = true;

  recordCurrentEntry();

  document.addEventListener("turbo:before-visit", () => {
    recordCurrentEntry();
  });

  document.addEventListener("turbo:visit", (event) => {
    const state = getTrailState();
    const action = event.detail?.action ?? null;
    state.pendingAction = action;
    if (action) state.lastNavigationAction = action;
  });

  document.addEventListener("turbo:load", () => {
    recordCurrentEntry();
    seedRequestedParent();
  });

  window.addEventListener("popstate", () => {
    const state = getTrailState();
    state.lastNavigationAction = "restore";
    recordCurrentEntry();
  });

  if (document.readyState !== "loading") {
    seedRequestedParent();
  }
}

// Rewrites the current history entry's URL the way a Turbo "replace" visit
// does, minus the request. A raw history.replaceState hides the new URL from
// Turbo. With other state, Turbo ignores Back to the entry. With Turbo's state
// kept, Turbo still caches the page under the old URL, so Back to the new one
// refetches the page instead of restoring it.
//
// Uses Turbo 8.0.13 internals, like the turbo:load listener in application.js.
// test/system/replace_url_back_test.rb fails if an upgrade moves them.
export default function replaceUrl(url) {
  const location = new URL(url, window.location.href);
  const { session } = Turbo;

  session.history.replace(location, session.history.restorationIdentifier);
  session.view.lastRenderedLocation = location;

  const state = getTrailState();
  if (state.index >= 0) {
    state.entries[state.index] = {
      ...state.entries[state.index],
      id: session.history.restorationIdentifier,
      restorationIndex: currentEntryIndex(),
      location: locationKey(location),
    };
    persistTrailState(state);
  }
}
