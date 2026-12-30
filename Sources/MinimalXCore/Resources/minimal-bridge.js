(() => {
  "use strict";

  if (globalThis.__minimalXBridge) {
    return;
  }

  const DOC_ID = Math.random().toString(36).slice(2) + "-" + Date.now().toString(36);

  const ALLOWED_HOSTS = new Set([
    "x.com",
    "www.x.com",
    "mobile.x.com",
    "twitter.com",
    "www.twitter.com",
    "mobile.twitter.com",
  ]);

  const AUTH_PATH_PREFIXES = [
    "/login",
    "/logout",
    "/i/flow",
    "/i/jf",
    "/account",
    "/i/oauth2",
    "/oauth",
    "/sessions",
  ];

  const SINGLE_THREAD_REGEX = /^\/[a-z0-9_]{1,15}\/status\/\d+$/;
  const MEDIA_OVERLAY_REGEX = /^\/[a-z0-9_]{1,15}\/status\/\d+\/(photo|video)\/\d+$/;

  const DIALOG_SELECTOR = '[role="dialog"], [role="alertdialog"], dialog';

  const HIDABLE_CONTAINER_SELECTORS = [
    'header[role="banner"]',
    '[data-testid="sidebarColumn"]',
    '[data-testid="DMDrawer"]',
    '[data-testid="GrokDrawer"]',
    '[data-testid="GrokDrawerHeader"]',
    'nav a[href="/i/grok"]',
    'nav a[href^="/i/premium"]',
    'aside a[href^="/i/premium"]',
    'nav a[href^="/i/verified"]',
    'aside a[href^="/i/verified"]',
  ];

  const DETAILED_TRIGGERS = new Set([
    "configure",
    "native",
    "health-check",
    "test-ready",
    "didFinish",
    "boot",
    "composer-fast",
  ]);

  const INITIAL_DEBOUNCE_MS = 16;
  const DEBOUNCE_MS = 150;
  const MAX_WAIT_MS = 750;
  const SCROLL_QUIET_MS = 200;

  const state = {
    minimalEnabled: true,
    hideComposer: true,
    layoutCSS: "",
    bootAt: performance.now(),
    readyReported: false,
    adoptedStyleSheetApplied: false,
    adoptedSheetInstance: null,
    lastReportSignature: "",
    observer: null,
    cachedComposerEl: null,
    lastRejectedAnchor: null,
    debounceTimer: null,
    firstDirtyAt: 0,
    lastScrollAt: 0,
    lastAtTop: true,
    evaluationCount: 0,
    photoViewer: false,
    contextPost: null,
  };

  function normalizedPath(pathname) {
    if (!pathname) return "/";
    let p = String(pathname).toLowerCase();
    while (p.length > 1 && p.endsWith("/")) {
      p = p.slice(0, -1);
    }
    return p;
  }

  function classifyLocation() {
    if (window.location.protocol !== "https:") return "disallowed";
    const host = window.location.hostname.toLowerCase().replace(/\.$/, "");
    if (!ALLOWED_HOSTS.has(host)) return "disallowed";

    const path = normalizedPath(window.location.pathname);
    if (AUTH_PATH_PREFIXES.some((prefix) => path === prefix || path.startsWith(prefix + "/"))) {
      return "auth";
    }
    if (path === "/settings" || path.startsWith("/settings/")) {
      return "settings";
    }
    if (path === "/") {
      return "root";
    }
    if (path === "/home") {
      return "home";
    }
    if (SINGLE_THREAD_REGEX.test(path)) {
      return "thread";
    }
    if (
      MEDIA_OVERLAY_REGEX.test(path) ||
      path === "/compose" ||
      path.startsWith("/compose/") ||
      path === "/i/display" ||
      path === "/i/keyboard_shortcuts"
    ) {
      return "overlay";
    }
    return "browse";
  }

  function isMinimalRouteKind(routeKind) {
    return routeKind === "home" || routeKind === "thread" || routeKind === "browse";
  }

  function isActiveDialog(dialog) {
    if (!dialog) return false;
    if (dialog.hidden || dialog.hasAttribute("hidden")) return false;
    if ((dialog.getAttribute("aria-hidden") || "").toLowerCase() === "true") return false;
    if (dialog.closest('[hidden], [aria-hidden="true"]')) return false;
    if (dialog.tagName === "DIALOG" && !dialog.open) return false;
    if (dialog.style && (dialog.style.display === "none" || dialog.style.visibility === "hidden")) {
      return false;
    }
    return true;
  }

  function getActiveDialogs() {
    const nodes = document.querySelectorAll(DIALOG_SELECTOR);
    if (nodes.length === 0) return [];
    const active = [];
    for (const node of nodes) {
      if (isActiveDialog(node)) {
        active.push(node);
      }
    }
    return active;
  }

  function hasChallengeOrPasswordDOM(activeDialogs) {
    if (
      document.querySelector(
        'input[type="password"], input[autocomplete="current-password"], input[autocomplete="username"], input[name="password"]'
      )
    ) {
      return true;
    }

    const iframes = document.querySelectorAll("iframe[src]");
    for (const frame of iframes) {
      const src = (frame.getAttribute("src") || "").toLowerCase();
      if (
        src.includes("arkoselabs") ||
        src.includes("funcaptcha") ||
        src.includes("challenges.cloudflare")
      ) {
        return true;
      }
    }

    for (const dialog of activeDialogs) {
      if (
        dialog.querySelector(
          'a[href*="/i/flow/login"], [data-testid="loginButton"], [data-testid="OCF_CallToAction_Button"]'
        )
      ) {
        return true;
      }
    }

    return false;
  }

  function hasAccountMarker() {
    // The compact layout replaces the account sidebar with a bottom navigation bar.
    // Public profiles also have articles. Only the signed-in navigation identifies a session.
    return document.querySelector(
      '[data-testid="SideNav_AccountSwitcher_Button"], [data-testid="AppTabBar_Profile_Link"], ' +
      '[data-app-frame] nav[data-bottom-bar]:has(a[href="/home"]):has(a[href="/notifications"])'
    ) !== null;
  }

  // Login/signup controls mean "signed out" only when no account UI is present: logged-in pages can
  // embed login-styled controls, and treating those as sign-out would reset the user's saved settings.
  function hasSignedOutMarker() {
    if (location.pathname === "/" && document.querySelector(
      'a[href^="/i/jf/onboarding/web?mode=login"], #landing-identifier'
    )) return !hasAccountMarker();
    return (
      document.querySelector(
        '[data-testid="loginButton"], [data-testid="signupButton"], [data-testid="login"]'
      ) !== null && !hasAccountMarker()
    );
  }

  function hasLoggedInMarker() {
    return hasAccountMarker();
  }

  function clearComposerTags() {
    if (state.cachedComposerEl) {
      state.cachedComposerEl.removeAttribute("data-xmin-role");
      state.cachedComposerEl = null;
    }
    const tagged = document.querySelectorAll('[data-xmin-role="inline-composer"]');
    for (const el of tagged) {
      el.removeAttribute("data-xmin-role");
    }
  }

  function syncDialogAncestors(activeDialogs) {
    const nextMarked = new Set();
    if (activeDialogs.length > 0) {
      for (const selector of HIDABLE_CONTAINER_SELECTORS) {
        const containers = document.querySelectorAll(selector);
        for (const container of containers) {
          if (activeDialogs.some((dialog) => dialog === container || container.contains(dialog))) {
            nextMarked.add(container);
          }
        }
      }
    }

    const currentMarked = document.querySelectorAll('[data-xmin-has-dialog="true"]');
    for (const el of currentMarked) {
      if (!nextMarked.has(el)) {
        el.removeAttribute("data-xmin-has-dialog");
      }
    }
    for (const el of nextMarked) {
      if (el.getAttribute("data-xmin-has-dialog") !== "true") {
        el.setAttribute("data-xmin-has-dialog", "true");
      }
    }
  }

  function unsafeComposerReason(el, primaryColumn) {
    if (el === primaryColumn) return "primaryColumn";
    // Never tag the sole root wrapper inside primaryColumn (which hosts header + composer + timeline).
    if (primaryColumn && el.parentElement === primaryColumn && primaryColumn.children.length === 1) {
      return "soleRoot";
    }
    if (el.closest(DIALOG_SELECTOR)) return "insideDialog";
    if (el.querySelector(DIALOG_SELECTOR)) return "containsDialog";
    if (el.querySelector('[role="tablist"] [role="tab"][aria-selected]')) return "tablist";
    if (el.querySelector('article[data-testid="tweet"]')) return "tweet";
    if (el.querySelector('[data-testid="cellInnerDiv"]')) return "cellInnerDiv";
    if (el.querySelector('[aria-label*="Timeline" i]')) return "timeline";
    if (el.querySelector("section")) return "section";
    if (el.querySelector('[data-testid="placementTracking"]')) return "placementTracking";
    if (el.querySelector("video")) return "video";
    return null;
  }

  const COMPOSER_ANCHOR_SELECTOR = '[data-testid="tweetTextarea_0"], [data-testid="tweetButtonInline"]';

  function isUnsafeComposerContainer(el, primaryColumn) {
    return unsafeComposerReason(el, primaryColumn) !== null;
  }

  function isCachedComposerValid(primaryColumn) {
    const el = state.cachedComposerEl;
    if (
      !el ||
      !el.isConnected ||
      !primaryColumn ||
      !primaryColumn.contains(el) ||
      el.getAttribute("data-xmin-role") !== "inline-composer" ||
      isUnsafeComposerContainer(el, primaryColumn)
    ) {
      return false;
    }
    // Invalidate cache if the composer anchor was moved out while leaving the empty wrapper connected.
    return el.querySelector(COMPOSER_ANCHOR_SELECTOR) !== null;
  }

  function tagSafeInlineComposer(primaryColumn, shouldHide) {
    if (!shouldHide || !primaryColumn) {
      clearComposerTags();
      return { hidden: false, includesPostButton: false, stopReason: "disabled", depth: 0 };
    }

    // Fast path: reuse cached composer section when still connected, tagged, safe, and still holding the composer.
    if (isCachedComposerValid(primaryColumn)) {
      const hasPost = state.cachedComposerEl.querySelector('[data-testid="tweetButtonInline"]') !== null;
      return { hidden: true, includesPostButton: hasPost, stopReason: "cached", depth: 0 };
    }

    const filterComposerAnchors = (nodes) =>
      Array.from(nodes).filter(
        (node) => !node.closest(DIALOG_SELECTOR) && !node.closest('article[data-testid="tweet"]')
      );

    let rawCandidates = filterComposerAnchors(
      primaryColumn.querySelectorAll('[data-testid="tweetTextarea_0"]')
    );
    if (rawCandidates.length === 0) {
      rawCandidates = filterComposerAnchors(
        primaryColumn.querySelectorAll('[data-testid="tweetButtonInline"]')
      );
    }

    if (rawCandidates.length !== 1) {
      clearComposerTags();
      return { hidden: false, includesPostButton: false, stopReason: `candidates=${rawCandidates.length}`, depth: 0 };
    }

    // Walk up past Draft.js/React Native Web wrapper layers (often 20-28 divs deep)
    // to capture the entire composer section (avatar, input, toolbar, Post button, divider).
    let current = rawCandidates[0];
    let bestSafe = null;
    let steps = 0;
    let stopReason = "maxDepth";

    while (current && current !== primaryColumn && steps < 35) {
      const reason = unsafeComposerReason(current, primaryColumn);
      if (reason !== null) {
        stopReason = reason;
        break;
      }
      bestSafe = current;
      current = current.parentElement;
      steps += 1;
    }

    if (!bestSafe || !primaryColumn.contains(bestSafe)) {
      clearComposerTags();
      return { hidden: false, includesPostButton: false, stopReason, depth: steps };
    }

    if (state.cachedComposerEl && state.cachedComposerEl !== bestSafe) {
      state.cachedComposerEl.removeAttribute("data-xmin-role");
    }
    if (bestSafe.getAttribute("data-xmin-role") !== "inline-composer") {
      bestSafe.setAttribute("data-xmin-role", "inline-composer");
    }
    state.cachedComposerEl = bestSafe;
    state.lastRejectedAnchor = null;
    const hasPost = bestSafe.querySelector('[data-testid="tweetButtonInline"]') !== null;
    return { hidden: true, includesPostButton: hasPost, stopReason, depth: steps };
  }

  // The account menu replaces X's navigation even when an overlay temporarily
  // unmounts the timeline. Keep this independent of the feed layout gate.
  const rail = 'html[data-xmin-rail="hidden"] header[role="banner"]';
  // X may place authentication controls directly inside the banner. Keep those
  // branches (and their ancestors) intact without exposing adjacent navigation.
  const protectedUI = `:is(${DIALOG_SELECTOR}, form, iframe, input, a[href*="/i/flow/login"],
    [data-testid="loginButton"], [data-testid="signupButton"], [data-testid="login"])`;
  // Compact Home puts the account, logo and subscription link in one row.
  // Leave the header itself in place so X measures and pins its own timeline tabs.
  const compactHomeRow = '[data-app-frame] main header[data-page-header][data-top-chrome] > div:has(> a[href="/home"]):has(button img):not(:has([role="tablist"]))';
  const railCSS = `
    html[data-xmin="on"][data-xmin-home] ${compactHomeRow}:not(:has(${protectedUI})) { display: none !important }
    ${rail}:not(:has(${protectedUI})) { display: none !important }
    ${rail}:has(${protectedUI}) { display: contents !important }
    ${rail} :not(${protectedUI}, ${protectedUI} *, :has(${protectedUI})) {
      display: none !important;
    }
  `;

  function syncRail(root, route) {
    if (!root) return;
    root.toggleAttribute("data-xmin-home", route === "home" && state.minimalEnabled);
    if (state.minimalEnabled && route !== "disallowed" && route !== "auth" && route !== "root") {
      ensureAdoptedStyleSheet();
      if (root.dataset.xminRail !== "hidden") root.dataset.xminRail = "hidden";
    } else if ("xminRail" in root.dataset) {
      delete root.dataset.xminRail;
    }
  }

  function ensureAdoptedStyleSheet() {
    if (state.adoptedStyleSheetApplied || !state.layoutCSS) {
      return state.adoptedStyleSheetApplied;
    }
    try {
      if (typeof CSSStyleSheet === "function" && "adoptedStyleSheets" in document) {
        const sheet = new CSSStyleSheet();
        sheet.replaceSync(state.layoutCSS + railCSS);
        document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];
        state.adoptedSheetInstance = sheet;
        state.adoptedStyleSheetApplied = true;
        return true;
      }
    } catch (_err) {
      state.adoptedStyleSheetApplied = false;
    }
    return false;
  }

  function collectGeometry(primaryColumn) {
    if (!primaryColumn) {
      return { primaryX: 0, primaryWidth: 0, viewportWidth: window.innerWidth || 0 };
    }
    const rect = primaryColumn.getBoundingClientRect();
    return {
      primaryX: Math.round(rect.x),
      primaryWidth: Math.round(rect.width),
      viewportWidth: Math.round(window.innerWidth || 0),
    };
  }

  function applyEarlyProvisionalHide() {
    const root = document.documentElement;
    if (!root || !state.minimalEnabled) {
      return;
    }
    const routeKind = classifyLocation();
    syncRail(root, routeKind);
    if (!isMinimalRouteKind(routeKind)) {
      return;
    }
    ensureAdoptedStyleSheet();
    if (root.dataset.xmin !== "on") {
      root.dataset.xmin = "on";
    }
  }

  // X's own Grok icon from its sidebar link, sent once per page so the app's Grok tab can show it.
  // Only the plain icon: on the Grok page (or when the link is marked current) X draws its
  // selected variant instead.
  let grokIconReported = false;
  function reportGrokIcon() {
    if (grokIconReported || classifyLocation() === "disallowed") return;
    const path = window.location.pathname.toLowerCase();
    if (path === "/i/grok" || path.startsWith("/i/grok/")) return;
    const link = document.querySelector('header[role="banner"] a[href="/i/grok"], nav[data-bottom-bar] a[href="/i/grok"]');
    if (!link) return;
    const current = link.getAttribute("aria-current");
    if ((current && current !== "false") || link.getAttribute("aria-selected") === "true") return;
    const svg = link.querySelector("svg");
    if (!svg) return;
    const paths = svg.querySelectorAll("path");
    if (paths.length !== 1 || svg.querySelector("circle, rect, polygon, ellipse, line, polyline, use, image")) return;
    grokIconReported = true;
    try {
      window.webkit.messageHandlers.minimalX.postMessage({
        kind: "grokIcon",
        viewBox: svg.getAttribute("viewBox") || "",
        d: paths[0].getAttribute("d") || "",
        fillRule: paths[0].getAttribute("fill-rule") || "",
      });
    } catch (_err) {
      // Ignore during teardown.
    }
  }

  // Read only the account controls in X's banner. A post or profile in the feed
  // must never supply the signed-in user's picture or profile link.
  let observedBanner = null;
  let lastAccountReport = "";
  let mountedAccount = null;
  const accountObserver = new MutationObserver(changes => {
    if (changes.some(m => m.attributeName !== "style" ||
        m.target.closest('[data-testid="SideNav_AccountSwitcher_Button"], [data-testid="AppTabBar_Profile_Link"]'))) {
      reportAccount();
    }
  });
  function accountPhoto(control) {
    if (!control) return "";
    const image = control.querySelector('img[src^="https://pbs.twimg.com/profile_images/"], img[src^="https://pbs.twimg.com/sticky/default_profile_images/"]');
    if (image) return image.src;
    // X also paints the account image as a background. Read only inline styles
    // inside the account control, without forcing a layout or inspecting posts.
    for (const node of [control, ...control.querySelectorAll('[style*="background-image"]')]) {
      const source = node.style.backgroundImage.match(/^url\(["']?(https:\/\/pbs\.twimg\.com\/(?:profile_images|sticky\/default_profile_images)\/[^"')]+)["']?\)$/);
      if (source) return source[1];
    }
    return "";
  }
  function reportAccount() {
    const route = classifyLocation();
    const banner = route !== "auth" && route !== "disallowed" && route !== "root"
      ? document.querySelector('header[role="banner"]') ||
        (route === "home" ? document.querySelector(compactHomeRow) :
          document.querySelector('[data-app-frame] [data-top-chrome]:has(button[aria-label="Account menu"])')) : null;
    if (banner !== observedBanner) {
      accountObserver.disconnect();
      observedBanner = banner;
      if (banner) accountObserver.observe(banner, {
        childList: true, subtree: true, attributes: true, attributeFilter: ["href", "src", "alt", "style", "data-testid"]
      });
    }
    const compact = banner && !banner.matches('header[role="banner"]');
    const account = compact ? banner.querySelector(route === "home" ?
      'button:has(img[alt^="@"])' : 'button[aria-label="Account menu"]') :
      banner?.querySelector('[data-testid="SideNav_AccountSwitcher_Button"]');
    const profile = banner?.querySelector('a[data-testid="AppTabBar_Profile_Link"]');
    // An empty document while loading is different from a mounted account disappearing.
    if (!account && !profile && !lastAccountReport) return;
    const paths = [];
    let handle = "";
    if (account || profile) {
      const links = compact ? document.querySelectorAll('[data-app-frame] nav[data-bottom-bar] a[href]') :
        banner.querySelectorAll("a[href]");
      for (const link of links) {
        const url = sameSiteURL(link.getAttribute("href"));
        if (!url || url.origin !== location.origin) continue;
        if (link === profile) handle = url.pathname.slice(1);
        paths.push(url.pathname);
      }
    }
    const owner = account?.querySelector('[data-testid^="UserAvatar-Container-"]');
    const ownerName = compact ? account?.querySelector('img[alt^="@"]')?.alt.slice(1) || "" :
      owner?.dataset.testid.slice("UserAvatar-Container-".length) || "";
    if (!handle) handle = ownerName;
    let avatar = accountPhoto(owner || account) || accountPhoto(profile);
    // X updates the profile link, avatar owner and image in separate mutations.
    // Bind the first complete pair to this control. A later image can arrive
    // before the next handle, so it must not overwrite that original pair.
    const control = account || profile;
    const name = handle.toLowerCase();
    if (control !== mountedAccount?.control) mountedAccount = null;
    if ((ownerName && name !== ownerName.toLowerCase()) ||
        (mountedAccount && name !== mountedAccount.name && avatar === mountedAccount.avatar)) {
      avatar = "";
    } else if ((profile || compact) && avatar && mountedAccount?.name === name) {
      // The next photo alone cannot identify a new account. Wait for its link.
      avatar = mountedAccount.avatar;
    } else if (avatar && name) {
      mountedAccount = {control, name, avatar};
    }
    const report = {kind: "accountNavigation", handle, avatar, paths};
    const key = JSON.stringify(report);
    if (key === lastAccountReport) return;
    lastAccountReport = key;
    try { window.webkit.messageHandlers.minimalX.postMessage(report); } catch (_) {}
  }

  function evaluate(trigger, forceReport) {
    state.evaluationCount += 1;
    reportTextFocus();
    reportGrokIcon();
    if (!observedBanner?.isConnected || trigger !== "mutation") reportAccount();
    scheduleOpenPanelButtons();

    const root = document.documentElement;
    const primaryColumn = document.querySelector('[data-testid="primaryColumn"]') ||
      document.querySelector('[data-app-frame] main');
    const hasPrimary = primaryColumn !== null;
    const activeDialogs = getActiveDialogs();
    const signedOut = hasSignedOutMarker();
    const loggedIn = !signedOut && hasLoggedInMarker();
    const authOrChallenge = hasChallengeOrPasswordDOM(activeDialogs);
    const routeKind = classifyLocation();
    syncRail(root, routeKind);
    const isDetailed = DETAILED_TRIGGERS.has(trigger);
    const now = performance.now();

    const postSelector = 'article[data-testid="tweet"], [data-app-frame] main [role="article"] article';
    const tweetCount = isDetailed
      ? document.querySelectorAll(postSelector).length
      : primaryColumn?.querySelector(postSelector) ? 1 : 0;

    // A public thread or profile can show real posts without account controls.
    // Let it render without treating those posts as proof of a signed-in session.
    const publicPosts = (routeKind === "thread" || routeKind === "browse") &&
      tweetCount > 0 && primaryColumn?.matches("[data-app-frame] main");

    let reason = "active";
    let shouldActivate = true;
    const currentlyActive = root && root.dataset.xmin === "on";

    if (!state.minimalEnabled) {
      shouldActivate = false;
      reason = "userDisabled";
      state.readyReported = true;
    } else if (routeKind === "auth" || authOrChallenge) {
      shouldActivate = false;
      reason = routeKind === "auth" && !authOrChallenge ? "disallowedRoute" : "authOrChallengeDetected";
      state.readyReported = true;
    } else if (signedOut) {
      shouldActivate = false;
      reason = "notLoggedIn";
      state.readyReported = true;
    } else if (routeKind === "overlay") {
      // Preserve existing minimal state on photo/video/compose overlays to avoid column jumps.
      shouldActivate = currentlyActive && hasPrimary && loggedIn;
      reason = shouldActivate ? "active" : "disallowedRoute";
      state.readyReported = true;
    } else if (!isMinimalRouteKind(routeKind)) {
      shouldActivate = false;
      reason = "disallowedRoute";
      state.readyReported = true;
    } else if (!hasPrimary || (!loggedIn && !publicPosts)) {
      // X is still starting or changing pages. Keep the user's hiding in place until there is a real
      // reason to drop it (Minimal turned off, sign-in or challenge, signed out, or a non-minimal page),
      // so hidden panels never show while a slow page loads. The app keeps the page covered meanwhile.
      shouldActivate = true;
      reason = "pending";
    } else {
      if (routeKind !== "home" || tweetCount > 0) {
        state.readyReported = true;
      }
    }

    let composerInfo = { hidden: false, includesPostButton: false, stopReason: "inactive", depth: 0 };
    // Hide Composer is independent of the left panel: it applies on logged-in /home in Minimal and Full X.
    // Never hide tweetTextarea_0 on thread or profile routes, auth flows, or signed-out pages.
    const allowComposerHide =
      state.hideComposer &&
      routeKind === "home" &&
      (shouldActivate || (hasPrimary && loggedIn && !authOrChallenge));
    if (root) {
      syncDialogAncestors(activeDialogs);
      if (allowComposerHide) {
        composerInfo = tagSafeInlineComposer(primaryColumn, true);
        if (root.dataset.xminComposer !== "hidden") {
          root.dataset.xminComposer = "hidden";
        }
      } else {
        clearComposerTags();
        if ("xminComposer" in root.dataset) {
          delete root.dataset.xminComposer;
        }
        composerInfo.stopReason = shouldActivate ? "disabled" : "inactive";
      }
    }
    if (shouldActivate && root) {
      ensureAdoptedStyleSheet();
      if (root.dataset.xmin !== "on") {
        root.dataset.xmin = "on";
      }
    } else if (root && "xmin" in root.dataset) {
      delete root.dataset.xmin;
    }

    const geometry = isDetailed
      ? collectGeometry(primaryColumn)
      : { primaryX: 0, primaryWidth: 0, viewportWidth: 0 };
    const atTop = window.scrollY <= 1;
    state.lastAtTop = atTop;

    const payload = {
      kind: "pageState",
      docId: DOC_ID,
      trigger: trigger || "evaluate",
      url: window.location.href,
      pathname: normalizedPath(window.location.pathname),
      routeKind,
      minimalRequested: state.minimalEnabled,
      minimalActive: root ? root.dataset.xmin === "on" : false,
      reason,
      hasPrimaryColumn: hasPrimary,
      hasLoggedInMarker: loggedIn,
      hasSignedOutMarker: signedOut,
      authOrChallengeDetected: authOrChallenge,
      hasOpenDialog: activeDialogs.length > 0,
      atTop,
      tweetCount,
      composerHidden: composerInfo.hidden,
      composerIncludesPostButton: composerInfo.includesPostButton,
      composerStopReason: composerInfo.stopReason,
      composerDepth: composerInfo.depth,
      adoptedStyleSheetApplied: state.adoptedStyleSheetApplied,
      primaryX: geometry.primaryX,
      primaryWidth: geometry.primaryWidth,
      viewportWidth: geometry.viewportWidth,
    };

    const signature = JSON.stringify([
      payload.url,
      payload.minimalRequested,
      payload.minimalActive,
      payload.reason,
      payload.hasPrimaryColumn,
      payload.hasLoggedInMarker,
      payload.hasSignedOutMarker,
      payload.authOrChallengeDetected,
      payload.hasOpenDialog,
      payload.tweetCount > 0,
      payload.composerHidden,
      payload.composerIncludesPostButton,
      payload.composerStopReason,
      payload.adoptedStyleSheetApplied,
    ]);

    if (forceReport || signature !== state.lastReportSignature) {
      state.lastReportSignature = signature;
      try {
        window.webkit?.messageHandlers?.minimalX?.postMessage(payload);
      } catch (_err) {
        // Ignore bridge post errors during teardown.
      }
    }

    return payload;
  }

  function flushScheduledEvaluate() {
    state.debounceTimer = null;
    const now = performance.now();
    const isInitialLoadWindow = !state.readyReported && now - state.bootAt < 3000;

    if (!isInitialLoadWindow) {
      const scrollAge = now - state.lastScrollAt;
      const waitElapsed = state.firstDirtyAt > 0 ? now - state.firstDirtyAt : 0;

      if (scrollAge < SCROLL_QUIET_MS && waitElapsed < MAX_WAIT_MS) {
        const delay = Math.min(SCROLL_QUIET_MS - scrollAge, MAX_WAIT_MS - waitElapsed);
        state.debounceTimer = window.setTimeout(flushScheduledEvaluate, Math.max(16, delay));
        return;
      }
    }

    state.firstDirtyAt = 0;
    evaluate("mutation", false);
  }

  function scheduleMutationEvaluate() {
    const now = performance.now();
    if (state.firstDirtyAt === 0) {
      state.firstDirtyAt = now;
    }

    if (state.debounceTimer !== null) {
      window.clearTimeout(state.debounceTimer);
      state.debounceTimer = null;
    }

    const isInitialLoadWindow = !state.readyReported && now - state.bootAt < 3000;
    if (isInitialLoadWindow) {
      state.debounceTimer = window.setTimeout(flushScheduledEvaluate, INITIAL_DEBOUNCE_MS);
      return;
    }

    const elapsed = now - state.firstDirtyAt;
    const remainingMax = Math.max(0, MAX_WAIT_MS - elapsed);
    const delay = Math.min(DEBOUNCE_MS, remainingMax);
    state.debounceTimer = window.setTimeout(flushScheduledEvaluate, delay);
  }

  function tryFastPathInMicrotask(hasAddedNodes) {
    if (!hasAddedNodes) return false;
    const root = document.documentElement;
    if (!root) return false;

    const routeKind = classifyLocation();
    if (!state.minimalEnabled) {
      return tryFullXComposerFastPath(root, routeKind);
    }
    if (!isMinimalRouteKind(routeKind)) return false;

    // Case A: Returning via SPA from a non-minimal route (e.g. /settings -> /home) where data-xmin is still off.
    if (root.dataset.xmin !== "on") {
      if (hasSignedOutMarker() || hasChallengeOrPasswordDOM(getActiveDialogs())) {
        return false;
      }
      // Runs synchronously in the MutationObserver microtask BEFORE WebKit paints the new route.
      state.lastRejectedAnchor = null;
      evaluate("spa-enter-fast", false);
      return true;
    }

    // Case B: Minimal mode is already active on /home; tag a newly mounted inline composer before first paint.
    if (!state.hideComposer || routeKind !== "home") return false;

    const primaryColumn = document.querySelector('[data-testid="primaryColumn"]');
    if (!primaryColumn) return false;
    if (isCachedComposerValid(primaryColumn)) return false;

    const anchor = primaryColumn.querySelector(COMPOSER_ANCHOR_SELECTOR);
    if (!anchor || anchor === state.lastRejectedAnchor) return false;

    // Runs synchronously in the MutationObserver microtask checkpoint BEFORE WebKit paints the frame.
    const info = tagSafeInlineComposer(primaryColumn, true);
    if (info.hidden) {
      evaluate("composer-fast", false);
      return true;
    }
    state.lastRejectedAnchor = anchor;
    return false;
  }

  // Full X (left panel open) with Hide Composer: tag the /home composer in the MutationObserver
  // microtask before first paint, on initial load and on SPA return to /home.
  function tryFullXComposerFastPath(root, routeKind) {
    if (!state.hideComposer || routeKind !== "home") return false;
    const primaryColumn = document.querySelector('[data-testid="primaryColumn"]');
    if (!primaryColumn) return false;
    if (root.dataset.xminComposer === "hidden" && isCachedComposerValid(primaryColumn)) return false;
    const anchor = primaryColumn.querySelector(COMPOSER_ANCHOR_SELECTOR);
    if (!anchor || anchor === state.lastRejectedAnchor) return false;
    if (hasSignedOutMarker() || !hasLoggedInMarker() || hasChallengeOrPasswordDOM(getActiveDialogs())) {
      return false;
    }
    const info = tagSafeInlineComposer(primaryColumn, true);
    if (info.hidden) {
      if (root.dataset.xminComposer !== "hidden") {
        root.dataset.xminComposer = "hidden";
      }
      evaluate("composer-fast", false);
      return true;
    }
    state.lastRejectedAnchor = anchor;
    return false;
  }

  function handlePassiveScroll() {
    state.lastScrollAt = performance.now();
    const atTop = window.scrollY <= 1;
    if (atTop !== state.lastAtTop) {
      state.lastAtTop = atTop;
      try {
        window.webkit?.messageHandlers?.minimalX?.postMessage({
          kind: "scrollEdge",
          atTop,
        });
      } catch (_err) {
        // Ignore during teardown.
      }
    }
  }

  function startObserver() {
    if (state.observer || !document.documentElement) return;
    const observer = new MutationObserver((mutations) => {
      let hasRelevantMutation = false;
      let hasAddedNodes = false;
      let hasSafetyAttrChange = false;

      for (const mutation of mutations) {
        if (mutation.type === "attributes") {
          const name = mutation.attributeName;
          if (
            name === "data-xmin" ||
            name === "data-xmin-has-dialog" ||
            name === "data-xmin-role"
          ) {
            continue;
          }
          if (name === "style") {
            const target = mutation.target;
            if (!target || typeof target.matches !== "function" || !target.matches(DIALOG_SELECTOR)) {
              continue;
            }
          }
          if (name === "src") {
            const target = mutation.target;
            if (!target || target.tagName !== "IFRAME") {
              continue;
            }
            hasSafetyAttrChange = true;
          } else if (
            name === "type" ||
            name === "autocomplete" ||
            name === "data-testid" ||
            name === "hidden" ||
            name === "aria-hidden"
          ) {
            hasSafetyAttrChange = true;
          }
          hasRelevantMutation = true;
        } else {
          hasRelevantMutation = true;
          if (mutation.type === "childList" && mutation.addedNodes && mutation.addedNodes.length > 0) {
            hasAddedNodes = true;
          }
        }
      }

      if (!hasRelevantMutation) {
        return;
      }

      if (hasAddedNodes) scheduleOpenPanelButtons();

      // The first X navigation can mount in the same document as sign-in.
      if (hasAddedNodes && state.minimalEnabled && !document.documentElement.dataset.xminRail) {
        syncRail(document.documentElement, classifyLocation());
      }

      // Drop minimal hiding synchronously before paint if login/password/challenge appears.
      const root = document.documentElement;
      if (
        root &&
        (root.dataset.xmin === "on" || root.dataset.xminComposer === "hidden") &&
        (hasAddedNodes || hasSafetyAttrChange)
      ) {
        if (hasSignedOutMarker() || hasChallengeOrPasswordDOM(getActiveDialogs())) {
          evaluate("safety-drop-fast", true);
          return;
        }
      }

      if (tryFastPathInMicrotask(hasAddedNodes)) {
        return;
      }

      scheduleMutationEvaluate();
    });
    observer.observe(document.documentElement, {
      childList: true,
      subtree: true,
      attributes: true,
      attributeFilter: [
        "role",
        "hidden",
        "aria-hidden",
        "open",
        "type",
        "autocomplete",
        "data-testid",
        "style",
        "src",
      ],
    });
    state.observer = observer;
  }

  // ---- Native photo viewer and post sharing ----

  const PHOTO_PATH_REGEX = /^\/([A-Za-z0-9_]{1,15})\/status\/(\d+)\/photo\/(\d+)$/;
  const POST_PATH_REGEX = /^\/([A-Za-z0-9_]{1,15})\/status\/(\d+)$/;
  const MEDIA_IMG_SELECTOR = 'img[src^="https://pbs.twimg.com/media/"]';

  function sameSiteURL(href) {
    try {
      const url = new URL(href, window.location.href);
      return ALLOWED_HOSTS.has(url.hostname) ? url : null;
    } catch (_err) {
      return null;
    }
  }

  function photoLink(anchor) {
    const url = anchor && sameSiteURL(anchor.getAttribute("href"));
    const match = url && url.pathname.match(PHOTO_PATH_REGEX);
    if (!match) return null;
    const img = anchor.querySelector(MEDIA_IMG_SELECTOR);
    if (!img) return null;
    return { handle: match[1], statusID: match[2], index: Number(match[3]), img, href: url.href };
  }

  function photoRect(anchor, img) {
    // X draws the photo as a background on a sibling of an invisible <img>; the link box is what shows.
    const r = anchor.getBoundingClientRect();
    const box = r.width > 0 && r.height > 0 ? r : img.getBoundingClientRect();
    return { x: box.left, y: box.top, w: box.width, h: box.height };
  }

  function handlePhotoClick(event) {
    if (!state.photoViewer || event.defaultPrevented || event.button !== 0) return;
    if (classifyLocation() === "disallowed") return;
    if (event.metaKey || event.altKey || event.ctrlKey || event.shiftKey) return;
    const target = event.target;
    const anchor = target && target.closest ? target.closest('a[href*="/photo/"]') : null;
    const clicked = photoLink(anchor);
    if (!clicked) return;

    // Every photo of the same post (a quoted post's photos belong to the quoted post).
    const scope = anchor.closest("article") || anchor.closest('[data-testid="cellInnerDiv"]') || document;
    const byIndex = new Map();
    for (const candidate of scope.querySelectorAll('a[href*="/photo/"]')) {
      const info = photoLink(candidate);
      if (!info || info.statusID !== clicked.statusID || byIndex.has(info.index)) continue;
      const alt = info.img.getAttribute("alt") || "";
      byIndex.set(info.index, Object.assign({ url: info.img.currentSrc || info.img.src, alt }, photoRect(candidate, info.img)));
    }
    const indices = Array.from(byIndex.keys()).sort((a, b) => a - b);
    if (indices.length === 0) return;

    event.preventDefault();
    event.stopPropagation();
    event.stopImmediatePropagation();
    try {
      window.webkit?.messageHandlers?.minimalX?.postMessage({
        kind: "openPhotos",
        post: `https://x.com/${clicked.handle}/status/${clicked.statusID}`,
        href: clicked.href,
        index: Math.max(0, indices.indexOf(clicked.index)),
        photos: indices.map((i) => byIndex.get(i)),
      });
    } catch (_err) {
      // Ignore during teardown.
    }
  }

  // Remembers the post under the last right-click, for the native Share Post / Copy Post Link items.
  // Compact posts put the timestamp directly on a tooltip link, without a time element.
  const compactTimestamp = 'a[data-base-ui-tooltip-trigger][href*="/status/"]';
  function postURLOfArticle(article) {
    if (!article) return null;
    for (const anchor of article.querySelectorAll(`a[href]:has(time), ${compactTimestamp}`)) {
      if (anchor.closest("article") !== article) continue;
      const url = sameSiteURL(anchor.getAttribute("href"));
      const match = url && url.pathname.match(POST_PATH_REGEX);
      if (match) return `https://x.com/${match[1]}/status/${match[2]}`;
    }
    return null;
  }

  function handleContextMenu(event) {
    const target = event.target;
    const onX = classifyLocation() !== "disallowed";
    const article = onX && target && target.closest ? target.closest("article") : null;
    state.contextPost = postURLOfArticle(article);
    // The link and photo under the click, for the native Open Link and Save Image items.
    let link = null;
    let image = null;
    if (onX && target && target.closest) {
      const anchor = target.closest("a[href]");
      if (anchor && /^https?:/i.test(anchor.href)) link = anchor.href;
      const photo = target.closest('[data-testid="tweetPhoto"]');
      const img = target.tagName === "IMG" ? target : photo && photo.querySelector("img");
      if (img && img.src) image = img.src;
    }
    try {
      window.webkit?.messageHandlers?.minimalX?.postMessage({
        kind: "contextPost",
        post: state.contextPost,
        link,
        image,
      });
    } catch (_err) {
      // Ignore during teardown.
    }
  }

  // ---------- Text focus (for ⌘V) ----------
  // ⌘V outside any text entry opens a copied X link as a new panel, so the app needs to know whether
  // the page's focus is in one: a text field, a text area, an editable area (the composer, DMs) or a
  // frame (unknown inside, so treated as text). Reported when it changes; also checked on every
  // evaluate(), since a box that is taken away while focused gets no blur.
  const NON_TEXT_INPUTS = new Set([
    "button", "checkbox", "color", "file", "hidden", "image", "radio", "range", "reset", "submit",
  ]);
  let reportedTextFocus = null;
  function isTextEntry(element) {
    if (!element || element === document.body || element === document.documentElement) return false;
    if (element.isContentEditable) return true;
    const tag = element.tagName;
    if (tag === "TEXTAREA" || tag === "IFRAME" || tag === "FRAME") return true;
    if (tag === "INPUT") return !NON_TEXT_INPUTS.has(String(element.type || "text").toLowerCase());
    return false;
  }
  function reportTextFocus() {
    const editing = isTextEntry(document.activeElement);
    if (editing === reportedTextFocus) return;
    reportedTextFocus = editing;
    try {
      window.webkit?.messageHandlers?.minimalX?.postMessage({ kind: "textFocus", editing });
    } catch (_err) {
      // Ignore during teardown.
    }
  }
  window.addEventListener("focusin", reportTextFocus, true);
  // Between focusout and the next focusin the focus is briefly on the page itself: look after both.
  window.addEventListener("focusout", () => setTimeout(reportTextFocus, 0), true);

  // ---------- Reply in a new panel ----------
  // A post's Reply button asks the app first. With room for another column, the app opens the post
  // there and its reply box gets the focus (`focusReply`); otherwise (5 columns, no app) it answers
  // "here" and the click is replayed, so X opens its own reply box in place, as always. The page's
  // own post (its status page) keeps X's reply behavior.
  const compactReply = '[data-engagement-action="reply"] button';
  const REPLY_TRIGGER = `article[data-testid="tweet"] [data-testid="reply"], [data-app-frame] main article ${compactReply}`;
  const REPLY_ANSWER_MS = 1500; // no answer from the app → reply here
  const REPLY_FOCUS_WAIT_MS = 45000; // a slow connection may take long to draw the reply box
  const replyPanel = { seq: 0, pending: new Map(), replaying: null, waiter: null };

  function statusIDOfPath(path) {
    const match = (path || "").replace(/\/+$/, "").match(POST_PATH_REGEX);
    return match ? match[2] : null;
  }

  function interceptReply(event) {
    if (event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
    if (classifyLocation() === "disallowed") return;
    const target = event.target;
    const button = target && target.closest ? target.closest(REPLY_TRIGGER) : null;
    if (!button || button === replyPanel.replaying) return;
    const post = postURLOfArticle(button.closest("article"));
    if (!post) return;
    const postID = statusIDOfPath(new URL(post).pathname);
    if (postID && postID === statusIDOfPath(location.pathname)) return;
    event.preventDefault();
    event.stopImmediatePropagation();
    const id = `reply-${++replyPanel.seq}`;
    replyPanel.pending.set(id, button);
    setTimeout(() => replyAnswer(id, false), REPLY_ANSWER_MS);
    try {
      window.webkit.messageHandlers.minimalX.postMessage({ kind: "replyInPanel", id, post });
    } catch (_err) {
      replyAnswer(id, false);
    }
  }

  // The app's answer: `opened` means the post is in a new column; otherwise reply here.
  function replyAnswer(id, opened) {
    const button = replyPanel.pending.get(id);
    if (!button) return false;
    replyPanel.pending.delete(id);
    if (opened || !button.isConnected) return false;
    replyPanel.replaying = button;
    try {
      button.click();
    } finally {
      replyPanel.replaying = null;
    }
    return true;
  }

  // In the new column: wait until this page shows the post and its reply box, then focus the box.
  // Resolves "focused", "abandoned" (the user clicked or typed first: their focus wins), or "timeout".
  function focusReply(statusID) {
    if (replyPanel.waiter) replyPanel.waiter("replaced");
    return new Promise((resolve) => {
      let observer = null;
      let timer = 0;
      const finish = (result) => {
        if (replyPanel.waiter !== finish) return;
        replyPanel.waiter = null;
        if (observer) observer.disconnect();
        clearTimeout(timer);
        window.removeEventListener("pointerdown", abandon, true);
        window.removeEventListener("keydown", abandon, true);
        resolve(result);
      };
      const abandon = (event) => {
        if (event.isTrusted) finish("abandoned");
      };
      const attempt = () => {
        if (String(statusID) !== statusIDOfPath(location.pathname)) return;
        const editor = [...document.querySelectorAll('[data-testid="tweetTextarea_0"]')]
          .find((element) => !element.closest('[role="dialog"]'));
        if (!editor) {
          // Compact threads open their editor from the post's Reply button.
          // Wait for the requested post itself, never a reply or a quoted post.
          if (document.querySelector('[role="dialog"]')) return;
          for (const button of document.querySelectorAll(`[data-app-frame] main article ${compactReply}`)) {
            const post = postURLOfArticle(button.closest("article"));
            if (post && statusIDOfPath(new URL(post).pathname) === String(statusID) && !button.disabled) {
              finish("opened");
              button.click();
              break;
            }
          }
          return;
        }
        editor.focus();
        if (document.activeElement === editor || editor.contains(document.activeElement)) finish("focused");
      };
      replyPanel.waiter = finish;
      observer = new MutationObserver(attempt);
      observer.observe(document.documentElement, { childList: true, subtree: true });
      timer = setTimeout(() => finish("timeout"), REPLY_FOCUS_WAIT_MS);
      window.addEventListener("pointerdown", abandon, true);
      window.addEventListener("keydown", abandon, true);
      attempt();
    });
  }

  // "Open in New Panel": a small button in each post's top-right row, left of X's Grok button.
  // Added in a microtask after new posts appear (before paint, and also in hidden preloaded pages,
  // where animation frames do not run); X's buttons are untouched.
  const OPEN_PANEL_ATTR = "data-xmin-open-panel";
  const OPEN_PANEL_SVG_PATH = "M6 3.5h7a2 2 0 0 1 2 2v13a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2v-13a2 2 0 0 1 2-2zM19.5 8.5v7M16 12h7";
  let openPanelScheduled = false;

  function scheduleOpenPanelButtons() {
    if (openPanelScheduled) return;
    openPanelScheduled = true;
    queueMicrotask(() => {
      openPanelScheduled = false;
      addOpenPanelButtons();
    });
  }

  // Where the button goes: at the front of the icon group that holds X's ⋯ button. On x.com the
  // name line holds the name and a column wrapper; inside the wrapper, a row holds X's Grok slot and
  // its ⋯ slot. The group is the first row-laid-out element under the name line on the way to ⋯ (or
  // the line's own child when nothing is laid out as a row). X may draw ⋯ first and add Grok a moment
  // later, next to ⋯ or in front of this button; either way the button is moved back to the front.
  // Posts without a name line get no button.
  function openPanelSpot(caret, article) {
    const path = [caret];
    while (path[0].parentElement && path[0].parentElement !== article &&
           !path[0].parentElement.querySelector('[data-testid="User-Name"]')) {
      path.unshift(path[0].parentElement);
    }
    const line = path[0].parentElement;
    if (!line || line === article) return null;
    const depth = path.findIndex((element, index) => index < path.length - 1 && isRowLayout(element));
    const row = depth >= 0 ? path[depth] : (path.length > 1 ? path[0] : line);
    let before = path[path.indexOf(row) + 1] || caret;
    while (before.previousElementSibling && isIconSlot(before.previousElementSibling)) {
      before = before.previousElementSibling;
    }
    // The stepping passes over this button too, so a button already at the front is left alone.
    return { row, before };
  }

  function isRowLayout(element) {
    const style = getComputedStyle(element);
    return (style.display === "flex" || style.display === "inline-flex") && style.flexDirection.startsWith("row");
  }

  function isIconSlot(element) {
    if (element.hasAttribute(OPEN_PANEL_ATTR)) return true;
    return (element.matches("button, [role=\"button\"]") || !!element.querySelector("button, [role=\"button\"]")) &&
      !element.querySelector('a[href], [data-testid="User-Name"]');
  }

  const compactMenuButton = '[data-app-frame] main article button[data-slot="xds-menu-trigger"][aria-haspopup="menu"]';
  const compactMore = `${compactMenuButton}:not([data-engagement-action]):not([data-base-ui-tooltip-trigger])`;

  function addOpenPanelButtons() {
    if (classifyLocation() === "disallowed") return;
    for (const caret of document.querySelectorAll(`article[data-testid="tweet"] [data-testid="caret"], ${compactMore}`)) {
      const article = caret.closest("article");
      if (!article) continue;
      let spot;
      if (caret.matches(compactMore)) {
        const row = caret.parentElement;
        if (caret.closest('[role="group"]') || article.querySelector(compactMore) !== caret ||
            !postURLOfArticle(article)) continue;
        spot = {row, before: row.firstElementChild};
      } else {
        spot = openPanelSpot(caret, article);
      }
      if (!spot) continue;
      const existing = [...article.querySelectorAll(`[${OPEN_PANEL_ATTR}]`)]
        .find(slot => slot.closest("article") === article);
      if (!existing) {
        spot.row.insertBefore(makeOpenPanelButton(caret), spot.before);
      } else if (spot.before !== existing) {
        spot.row.insertBefore(existing, spot.before);
      }
    }
  }

  function makeOpenPanelButton(caret) {
    const grey = getComputedStyle(caret.firstElementChild || caret).color || "rgb(113, 118, 123)";
    const slot = document.createElement("div");
    slot.setAttribute(OPEN_PANEL_ATTR, "");
    slot.style.display = "flex";
    slot.style.alignItems = "center";
    const button = document.createElement("button");
    button.type = "button";
    button.title = "Open in New Panel";
    button.setAttribute("aria-label", "Open in New Panel");
    Object.assign(button.style, {
      position: "relative", display: "flex", alignItems: "center", justifyContent: "center",
      width: "19px", height: "20px", padding: "0", margin: "0", border: "0",
      background: "transparent", color: grey, cursor: "pointer", outline: "none",
    });
    const halo = document.createElement("div");
    Object.assign(halo.style, {
      position: "absolute", left: "-8px", top: "-8px", right: "-8px", bottom: "-8px",
      borderRadius: "9999px", background: "transparent", transition: "background-color 0.2s",
      pointerEvents: "none",
    });
    const svgNS = "http://www.w3.org/2000/svg";
    const svg = document.createElementNS(svgNS, "svg");
    svg.setAttribute("viewBox", "0 0 24 24");
    svg.setAttribute("width", "18.75");
    svg.setAttribute("height", "18.75");
    svg.setAttribute("aria-hidden", "true");
    const path = document.createElementNS(svgNS, "path");
    path.setAttribute("d", OPEN_PANEL_SVG_PATH);
    path.setAttribute("fill", "none");
    path.setAttribute("stroke", "currentColor");
    path.setAttribute("stroke-width", "1.75");
    path.setAttribute("stroke-linecap", "round");
    path.setAttribute("stroke-linejoin", "round");
    svg.appendChild(path);
    button.append(halo, svg);
    button.addEventListener("pointerenter", () => {
      button.style.color = "rgb(29, 155, 240)";
      halo.style.background = "rgba(29, 155, 240, 0.1)";
    });
    button.addEventListener("pointerleave", () => {
      button.style.color = grey;
      halo.style.background = "transparent";
    });
    // The post's own click (open it here) must never see these.
    for (const type of ["pointerdown", "mousedown", "pointerup", "mouseup"]) {
      button.addEventListener(type, (event) => event.stopPropagation());
    }
    button.addEventListener("click", (event) => {
      event.preventDefault();
      event.stopPropagation();
      // Read at click time: X reuses post cells while the feed scrolls.
      const post = postURLOfArticle(button.closest("article"));
      if (!post) return;
      try {
        window.webkit.messageHandlers.minimalX.postMessage({ kind: "openPostInPanel", post });
      } catch (_err) {
        // Ignore during teardown.
      }
    });
    slot.appendChild(button);
    return slot;
  }

  // Native post menus: a post's ⋯, Repost and Share buttons open X's menu as usual. It is hidden as it
  // appears (in the MutationObserver microtask, before paint), its items go to the app as a native
  // menu, and the pick is clicked on X's real item. X's menu shows again whenever anything goes wrong
  // (unreadable items, no answer from the app, a menu that does not close): never open but hidden.
  // In the compact action bar both Repost and Share lack test ids.
  const NATIVE_SHARE_TRIGGER = 'article [role="group"] button[aria-haspopup="menu"]:not([data-testid]):not([data-slot]), ' +
    'article button[data-engagement-action="share"][aria-haspopup="menu"]';
  const NATIVE_MENU_TRIGGERS =
    'article [data-testid="caret"], article [data-testid="retweet"], article [data-testid="unretweet"], ' +
    `${compactMore}, article [data-engagement-action="retweet"] button[aria-haspopup="menu"], ${NATIVE_SHARE_TRIGGER}`;
  const NATIVE_MENU_APPEAR_MS = 800; // trigger click → X's menu appears
  const NATIVE_MENU_ANSWER_MS = 1000; // menu sent → the app says it is showing it
  const NATIVE_MENU_CLOSE_MS = 600; // pick or dismiss → X's menu is gone
  const nativeMenu = { enabled: false, pending: null, observer: null, current: null, seq: 0 };

  function armNativeMenu(event) {
    if (!nativeMenu.enabled || classifyLocation() === "disallowed") return;
    const target = event.target;
    const trigger = target && target.closest ? target.closest(NATIVE_MENU_TRIGGERS) : null;
    // A click while X's menu is open closes it; nothing to take over.
    if (!trigger || trigger.getAttribute("aria-expanded") === "true") return;
    const pending = { trigger, at: performance.now() };
    nativeMenu.pending = pending;
    if (!nativeMenu.observer) nativeMenu.observer = new MutationObserver(onNativeMenuMutations);
    nativeMenu.observer.observe(document.documentElement, { childList: true, subtree: true });
    setTimeout(() => {
      if (nativeMenu.pending === pending) disarmNativeMenu();
    }, NATIVE_MENU_APPEAR_MS);
  }

  function disarmNativeMenu() {
    nativeMenu.pending = null;
    if (nativeMenu.observer) nativeMenu.observer.disconnect();
  }

  function onNativeMenuMutations(mutations) {
    const pending = nativeMenu.pending;
    if (!pending) return disarmNativeMenu();
    for (const mutation of mutations) {
      for (const node of mutation.addedNodes) {
        if (node.nodeType !== 1) continue;
        const menu = node.matches('[role="menu"]') ? node : node.querySelector('[role="menu"]');
        if (!menu) continue;
        const matchesTrigger = menu.dataset.slot === "xds-menu-content"
          ? pending.trigger.id && menu.getAttribute("aria-labelledby") === pending.trigger.id
          : menu.closest("#layers");
        if (matchesTrigger) {
          disarmNativeMenu();
          takeNativeMenu(menu, pending.trigger);
          return;
        }
      }
    }
  }

  function takeNativeMenu(menu, trigger) {
    const elements = [...menu.querySelectorAll('[role="menuitem"]')];
    if (elements.length === 0 || elements.length > 40) return;
    menu.style.setProperty("opacity", "0", "important");
    const items = elements.map((el) => ({
      title: ((el.innerText || el.textContent || "").split("\n")[0] || "").trim(),
      testid: el.getAttribute("data-testid") || "",
      disabled: el.getAttribute("aria-disabled") === "true",
    }));
    const menuState = {
      id: `${DOC_ID}-${++nativeMenu.seq}`,
      menu,
      trigger,
      elements,
      timer: 0,
      revealed: false,
    };
    if (items.some((item) => !item.title)) return revealNativeMenu(menuState, "unreadable");
    if (nativeMenu.current) revealNativeMenu(nativeMenu.current, "replaced");
    nativeMenu.current = menuState;
    menuState.timer = setTimeout(() => revealNativeMenu(menuState, "no-answer"), NATIVE_MENU_ANSWER_MS);
    const rect = trigger.getBoundingClientRect();
    try {
      window.webkit.messageHandlers.minimalX.postMessage({
        kind: "nativeMenu",
        id: menuState.id,
        items,
        anchor: { x: rect.left, y: rect.top, width: rect.width, height: rect.height },
        viewportWidth: window.innerWidth,
        menu: trigger.matches(NATIVE_SHARE_TRIGGER) ? "share" : "post",
        post: postURLOfArticle(trigger.closest("article")),
      });
    } catch (_err) {
      revealNativeMenu(menuState, "no-app");
    }
  }

  // Shows X's own menu again (when it is still open) and lets go of it.
  function revealNativeMenu(menuState, reason) {
    clearTimeout(menuState.timer);
    if (!menuState.revealed) {
      menuState.revealed = true;
      menuState.menu.style.removeProperty("opacity");
      if (reason && menuState.menu.isConnected) {
        try {
          window.webkit.messageHandlers.minimalX.postMessage({ kind: "nativeMenuFallback", reason });
        } catch (_err) {
          // Ignore during teardown.
        }
      }
    }
    if (nativeMenu.current === menuState) nativeMenu.current = null;
  }

  // The app is about to show its menu: true when X's menu is still hidden and waiting for it.
  function nativeMenuShown(id) {
    const menuState = nativeMenu.current;
    if (!menuState || menuState.id !== id || menuState.revealed || !menuState.menu.isConnected) return false;
    clearTimeout(menuState.timer);
    return true;
  }

  // The app's menu closed: clicks the picked item on X's menu, or closes X's menu (index -1).
  function nativeMenuChoose(id, index) {
    const menuState = nativeMenu.current;
    if (!menuState || menuState.id !== id) return "stale";
    clearTimeout(menuState.timer);
    const { menu, trigger, elements } = menuState;
    if (!menu.isConnected) {
      nativeMenu.current = null;
      return "gone";
    }
    const picked = index >= 0 && index < elements.length ? elements[index] : null;
    if (picked && picked.isConnected) {
      picked.click();
    } else if (trigger.isConnected && trigger.getAttribute("aria-expanded") === "true") {
      trigger.click();
    } else {
      // The button left the page (the feed re-rendered): X's full-screen backdrop closes the menu.
      const backdrop = [...(menu.parentElement ? menu.parentElement.children : [])].find((el) => el !== menu);
      if (backdrop) backdrop.click();
    }
    menuState.timer = setTimeout(() => {
      if (menu.isConnected) revealNativeMenu(menuState, "still-open");
      else if (nativeMenu.current === menuState) nativeMenu.current = null;
    }, NATIVE_MENU_CLOSE_MS);
    return "ok";
  }

  function setNativeMenus(on) {
    nativeMenu.enabled = on === true;
    if (!nativeMenu.enabled) {
      disarmNativeMenu();
      if (nativeMenu.current) revealNativeMenu(nativeMenu.current, null);
    }
  }

  // Fetching a photo's sharp size ahead of the click: after a short hover (not while the feed just
  // scrolls under the pointer), and at once when a click starts pressing on it.
  const PHOTO_HOVER_DWELL_MS = 120;
  const prefetchedPhotoURLs = new Set();
  let photoHoverTimer = 0;
  let photoHoverAnchor = null;

  function hoveredPhotoSource(event) {
    if (!state.photoViewer || classifyLocation() === "disallowed") return null;
    const target = event.target;
    const anchor = target && target.closest ? target.closest('a[href*="/photo/"]') : null;
    const info = anchor && photoLink(anchor);
    const src = info && (info.img.currentSrc || info.img.src);
    return src ? { anchor, src } : null;
  }

  function prefetchPhoto(src) {
    if (prefetchedPhotoURLs.has(src)) return;
    if (prefetchedPhotoURLs.size >= 64) {
      prefetchedPhotoURLs.clear();
    }
    prefetchedPhotoURLs.add(src);
    try {
      window.webkit?.messageHandlers?.minimalX?.postMessage({
        kind: "prefetchPhoto",
        url: src,
      });
    } catch (_err) {
      // Ignore during teardown.
    }
  }

  function cancelPhotoHover() {
    if (photoHoverTimer) clearTimeout(photoHoverTimer);
    photoHoverTimer = 0;
    photoHoverAnchor = null;
  }

  function handlePhotoHover(event) {
    const hovered = hoveredPhotoSource(event);
    if (!hovered) {
      cancelPhotoHover();
      return;
    }
    if (hovered.anchor === photoHoverAnchor || prefetchedPhotoURLs.has(hovered.src)) return;
    cancelPhotoHover();
    photoHoverAnchor = hovered.anchor;
    photoHoverTimer = setTimeout(() => {
      photoHoverTimer = 0;
      photoHoverAnchor = null;
      prefetchPhoto(hovered.src);
    }, PHOTO_HOVER_DWELL_MS);
  }

  function handlePhotoPress(event) {
    if (event.button !== 0) return;
    const pressed = hoveredPhotoSource(event);
    if (!pressed) return;
    cancelPhotoHover();
    prefetchPhoto(pressed.src);
  }

  window.addEventListener("pointerover", handlePhotoHover, { capture: true, passive: true });
  window.addEventListener("pointerdown", handlePhotoPress, { capture: true, passive: true });
  window.addEventListener("click", handlePhotoClick, true);
  window.addEventListener("contextmenu", handleContextMenu, true);
  window.addEventListener("click", armNativeMenu, true);
  window.addEventListener("click", interceptReply, true);

  window.addEventListener("scroll", handlePassiveScroll, { passive: true });
  window.addEventListener("popstate", () => {
    state.lastRejectedAnchor = null;
    evaluate("popstate", true);
  });
  window.addEventListener("hashchange", () => evaluate("hashchange", true));
  window.addEventListener("pageshow", () => evaluate("pageshow", true));

  globalThis.__minimalXBridge = {
    configure(config) {
      if (typeof config?.minimalEnabled === "boolean") {
        state.minimalEnabled = config.minimalEnabled;
      }
      if (typeof config?.hideComposer === "boolean") {
        state.hideComposer = config.hideComposer;
      }
      if (typeof config?.layoutCSS === "string" && config.layoutCSS.length > 0) {
        state.layoutCSS = config.layoutCSS;
      }
      if (typeof config?.photoViewer === "boolean") {
        state.photoViewer = config.photoViewer;
      }
      if (typeof config?.nativeMenus === "boolean") {
        setNativeMenus(config.nativeMenus);
      }
      state.lastRejectedAnchor = null;
      startObserver();
      return evaluate("configure", true);
    },
    evaluate(trigger) {
      startObserver();
      return evaluate(trigger || "native", true);
    },
    setNativeMenus,
    replyAnswer,
    focusReply,
    nativeMenuShown,
    nativeMenuChoose,
    nativeMenuCancel(id) {
      const menuState = nativeMenu.current;
      if (menuState && menuState.id === id) revealNativeMenu(menuState, "app-declined");
    },
    scrollToTopSmart() {
      const vh = window.innerHeight || 900;
      if (window.scrollY > 3 * vh) {
        window.scrollTo(0, vh);
      }
      window.scrollTo({ top: 0, behavior: "smooth" });
      return window.scrollY;
    },
    pauseAllMedia() {
      const media = document.querySelectorAll("video, audio");
      let pausedCount = 0;
      for (const el of media) {
        if (typeof el.pause === "function" && !el.paused) {
          el.pause();
          pausedCount += 1;
        }
      }
      return pausedCount;
    },
    // Navigates through X's own router by clicking its existing nav link (present even while the
    // left panel is hidden). Returns false when no logged-in X link exists, so native code can full-load.
    // Moves an already loaded, signed-in X page to another X page through X's own router (the
    // history API plus the popstate event its router listens to), without reloading the app. Resolves
    // true once the main column shows the new page, false when this cannot be done or it did not render.
    async navigateToPage(href) {
      if (classifyLocation() === "disallowed" || classifyLocation() === "auth") return false;
      if (hasSignedOutMarker() || !hasLoggedInMarker()) return false;
      const target = sameSiteURL(href);
      if (!target || target.origin !== window.location.origin) return false;
      const wanted = target.pathname + target.search + target.hash;
      if (wanted === window.location.pathname + window.location.search + window.location.hash) return true;
      const primary = document.querySelector('[data-testid="primaryColumn"]');
      if (!primary) return false;
      const before = new Set(primary.querySelectorAll("section"));
      try {
        history.pushState({}, "", wanted);
        window.dispatchEvent(new PopStateEvent("popstate", { state: history.state }));
      } catch (_err) {
        return false;
      }
      // X's router has taken the page once its old sections leave or new ones appear. If it has not
      // started within a moment, the caller does a full load instead. Once it has, wait as long as the
      // network needs (a slow connection must not turn one page change into a second, full load).
      // Measured in real time: timers in a page out of sight can run late.
      const startedAt = performance.now();
      let started = false;
      while (performance.now() - startedAt < 60000) {
        await new Promise((resolve) => setTimeout(resolve, 100));
        const column = document.querySelector('[data-testid="primaryColumn"]');
        if (column && Array.from(column.querySelectorAll("section")).some((section) => !before.has(section))) {
          return window.location.pathname === target.pathname;
        }
        if (!column || Array.from(before).some((section) => !section.isConnected)) {
          started = true;
        }
        if (!started && performance.now() - startedAt >= 1500) {
          return false;
        }
      }
      return started;
    },
    navigateInApp(path) {
      if (classifyLocation() === "auth" || hasSignedOutMarker() || !hasLoggedInMarker()) return false;
      const target = normalizedPath(path);
      for (const link of document.querySelectorAll('nav a[href], header[role="banner"] a[href]')) {
        let href;
        try {
          href = new URL(link.getAttribute("href"), window.location.href);
        } catch (_err) {
          continue;
        }
        if (href.origin === window.location.origin && normalizedPath(href.pathname) === target &&
            (!link.target || link.target === "_self")) {
          link.click();
          return true;
        }
      }
      return false;
    },
    getDocumentID() {
      return DOC_ID;
    },
    getEvaluationCount() {
      return state.evaluationCount;
    },
    resetEvaluationCount() {
      state.evaluationCount = 0;
    },
  };

  if (globalThis.__minimalXInitialConfig) {
    const cfg = globalThis.__minimalXInitialConfig;
    if (typeof cfg.minimalEnabled === "boolean") state.minimalEnabled = cfg.minimalEnabled;
    if (typeof cfg.hideComposer === "boolean") state.hideComposer = cfg.hideComposer;
    if (typeof cfg.layoutCSS === "string") state.layoutCSS = cfg.layoutCSS;
    if (typeof cfg.photoViewer === "boolean") state.photoViewer = cfg.photoViewer;
    if (typeof cfg.nativeMenus === "boolean") setNativeMenus(cfg.nativeMenus);
  }

  reportTextFocus();
  // Apply hiding & layout sheet immediately at document-start before first paint.
  applyEarlyProvisionalHide();
  startObserver();
  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", () => evaluate("dom-ready", true), { once: true });
  } else {
    evaluate("boot", true);
  }
})();
