import { trackDemo } from "./analytics";

interface DesktopActions {
  sleepIsPrevented: () => boolean;
  allowSleep: () => void;
  openSleepless: () => void;
}

export function setupAppleDesktop(demo: HTMLElement, actions: DesktopActions) {
  function find<T extends HTMLElement = HTMLElement>(selector: string) {
    return demo.querySelector<T>(selector)!;
  }

  const desktop = find(".desktop");
  const systemBar = find(".system-bar");
  const trigger = find<HTMLButtonElement>(".apple-trigger");
  const popover = find("[data-apple-popover]");

  const menu = find("#apple-menu");
  const recents = find("#apple-recents");
  const recentItem = find<HTMLButtonElement>("[data-recents]");

  const about = find("[data-about-window]");
  const close = find<HTMLButtonElement>(".traffic-close");
  const handle = find("[data-drag-handle]");

  const prompt = find(".sleep-prompt");
  const asleep = find(".sleep-screen");
  const surfaces = find(".app-surfaces");
  const appleHint = find("[data-apple-hint]");

  function updateDesktop() {
    const menuOpen = !popover.hidden;
    const showApp = !menuOpen && about.hidden && prompt.hidden && asleep.hidden;

    find("[data-hint]").hidden = !showApp;
    appleHint.hidden = showApp;

    if (menuOpen) appleHint.textContent = "Choose About This Mac or try Sleep.";
    else if (!about.hidden)
      appleHint.textContent = "Drag the title bar to move the window.";
    else if (!prompt.hidden)
      appleHint.textContent = "Sleep uses the current Prevent Sleep setting.";
    else if (!asleep.hidden)
      appleHint.textContent = "Wake the preview Mac to return to Sleepless.";

    surfaces.inert = !prompt.hidden || !asleep.hidden;
    trigger.setAttribute("aria-expanded", String(menuOpen));
    systemBar.inert = !asleep.hidden;
  }

  function hideRecents() {
    recents.hidden = true;
    recentItem.setAttribute("aria-expanded", "false");
  }

  function closeMenu(restoreFocus: boolean) {
    hideRecents();
    popover.hidden = true;
    updateDesktop();

    if (restoreFocus) trigger.focus({ preventScroll: true });
  }

  function dismiss(restoreFocus = false) {
    about.hidden = true;
    prompt.hidden = true;
    asleep.hidden = true;

    closeMenu(restoreFocus);
  }

  function items(container: HTMLElement) {
    return Array.from(
      container.querySelectorAll<HTMLButtonElement>(
        '[role="menuitem"]:enabled',
      ),
    );
  }

  function openMenu(last = false) {
    prompt.hidden = true;
    popover.hidden = false;
    updateDesktop();

    const choices = items(menu);
    choices[last ? choices.length - 1 : 0].focus({ preventScroll: true });
  }

  trigger.addEventListener("click", () => {
    if (popover.hidden) openMenu();
    else closeMenu(true);
  });

  trigger.addEventListener("keydown", (event) => {
    if (event.key !== "ArrowDown" && event.key !== "ArrowUp") return;

    event.preventDefault();
    openMenu(event.key === "ArrowUp");
  });

  function openRecents() {
    recents.hidden = false;
    recentItem.setAttribute("aria-expanded", "true");
    items(recents)[0].focus({ preventScroll: true });
  }

  recentItem.addEventListener("click", openRecents);
  find("[data-recent-app]").addEventListener("click", actions.openSleepless);
  find("[data-open-sleepless]").addEventListener(
    "click",
    actions.openSleepless,
  );

  popover.addEventListener("keydown", (event) => {
    const target = event.target as HTMLButtonElement;
    const group = target.closest<HTMLElement>('[role="menu"]');
    if (!group) return;

    if (group === recents && ["ArrowLeft", "Escape"].includes(event.key)) {
      event.preventDefault();
      event.stopPropagation();
      hideRecents();
      recentItem.focus();
      return;
    }

    if (target === recentItem && event.key === "ArrowRight") {
      event.preventDefault();
      openRecents();
      return;
    }

    const choices = items(group);
    const index = choices.indexOf(target);
    const next: Record<string, number> = {
      ArrowDown: (index + 1) % choices.length,
      ArrowUp: (index + choices.length - 1) % choices.length,
      Home: 0,
      End: choices.length - 1,
    };

    if (next[event.key] !== undefined) {
      event.preventDefault();
      choices[next[event.key]].focus();
    }
  });

  function dismissMenuOutside(event: Event) {
    if (popover.hidden || !(event.target instanceof Node)) return;
    if (popover.contains(event.target) || trigger.contains(event.target))
      return;

    closeMenu(false);
  }

  document.addEventListener("pointerdown", dismissMenuOutside);
  document.addEventListener("focusin", dismissMenuOutside);

  function positionWindow(x: number, y: number) {
    const width = desktop.clientWidth - about.offsetWidth - 5;
    const height = desktop.clientHeight - about.offsetHeight - 5;

    about.style.left = `${Math.max(5, Math.min(x, width))}px`;
    about.style.top = `${Math.max(systemBar.offsetHeight + 2, Math.min(y, height))}px`;
  }

  function showAbout(view: string) {
    const wasClosed = about.hidden;
    about.hidden = false;
    closeMenu(false);

    find('[data-about-page="about"]').hidden = view !== "about";
    find('[data-about-page="settings"]').hidden = view !== "settings";
    about.setAttribute(
      "aria-label",
      view === "about" ? "About This Mac" : "System Settings, About",
    );

    const x = wasClosed
      ? (desktop.clientWidth - about.offsetWidth) / 2
      : about.offsetLeft;
    const y = wasClosed
      ? (desktop.clientHeight - about.offsetHeight + systemBar.offsetHeight) / 2
      : about.offsetTop;

    positionWindow(x, y);
    close.focus({ preventScroll: true });
  }

  menu.querySelectorAll<HTMLButtonElement>("[data-view]").forEach((button) => {
    button.addEventListener("click", () => showAbout(button.dataset.view!));
  });

  close.addEventListener("click", () => dismiss(true));
  find("[data-more-info]").addEventListener("click", () =>
    showAbout("settings"),
  );
  find("[data-back-about]").addEventListener("click", () => showAbout("about"));

  handle.addEventListener("pointerdown", (event) => {
    if (
      event.button !== 0 ||
      !event.isPrimary ||
      (event.target as Element).closest("button")
    )
      return;
    const offsetX = event.clientX - about.offsetLeft;
    const offsetY = event.clientY - about.offsetTop;

    function move(moveEvent: PointerEvent) {
      if (moveEvent.pointerId === event.pointerId) {
        positionWindow(
          moveEvent.clientX - offsetX,
          moveEvent.clientY - offsetY,
        );
      }
    }

    handle.setPointerCapture(event.pointerId);
    handle.addEventListener("pointermove", move);
    handle.addEventListener(
      "lostpointercapture",
      () => handle.removeEventListener("pointermove", move),
      { once: true },
    );
  });

  new ResizeObserver(() => {
    if (!about.hidden) positionWindow(about.offsetLeft, about.offsetTop);
  }).observe(desktop);

  function startSleep() {
    about.hidden = true;
    prompt.hidden = true;
    asleep.hidden = false;
    closeMenu(false);

    find("[data-wake]").focus({ preventScroll: true });
  }

  find("[data-sleep]").addEventListener("click", () => {
    if (!actions.sleepIsPrevented()) {
      startSleep();
      trackDemo("apple_menu", "mac_sleep", "slept");
      return;
    }

    about.hidden = true;
    prompt.hidden = false;
    closeMenu(false);
    find("[data-keep-awake]").focus({ preventScroll: true });
    trackDemo("apple_menu", "mac_sleep", "blocked");
  });

  find("[data-allow-sleep]").addEventListener("click", () => {
    actions.allowSleep();
    startSleep();
    trackDemo("apple_menu", "mac_sleep", "allowed_sleep");
  });

  find("[data-keep-awake]").addEventListener("click", () => {
    dismiss(true);
    trackDemo("apple_menu", "mac_sleep", "kept_awake");
  });

  find("[data-wake]").addEventListener("click", () => {
    dismiss(true);
    trackDemo("apple_menu", "mac_sleep", "woke");
  });

  demo.addEventListener("keydown", (event) => {
    if (event.key !== "Escape") return;
    if (!popover.hidden) closeMenu(true);
    else if (!about.hidden || !prompt.hidden) dismiss(true);
  });

  return { dismiss };
}
