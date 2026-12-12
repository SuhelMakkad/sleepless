import { connectQuickWidget, timeFormat } from "./quick-widget";
import { setupAppleDesktop } from "./apple-desktop";
import { trackDemo } from "./analytics";
import { defaultPresets, durationLabel } from "./timer-presets";

const demo = document.querySelector<HTMLElement>("#playground")!;
const quickWidget = document.querySelector<HTMLElement>(".quick-widget")!;
const previewOptions = demo.querySelectorAll<HTMLButtonElement>("[data-preview]");
const switches = demo.querySelectorAll<HTMLButtonElement>("[data-toggle]");

function element<T extends HTMLElement = HTMLElement>(selector: string) {
  return demo.querySelector<T>(selector)!;
}

const cupMenu = {
  trigger: element<HTMLButtonElement>(".system-cup"),
  panel: element("#sleepless-menu"),
  hint: "Choose how long to keep your Mac awake.",
};

const batteryMenu = {
  trigger: element<HTMLButtonElement>(".battery-trigger"),
  panel: element("#battery-menu"),
  hint: "Choose an energy mode for the preview Mac.",
};

const controlCenter = {
  trigger: element<HTMLButtonElement>(".cc-bar-icon"),
  panel: element("#control-center"),
  hint: "Toggle Prevent Sleep or choose Edit Controls to resize it.",
};

const hint = element("[data-hint]");
const desktopHint = hint.textContent;
let openBarMenu: typeof cupMenu | undefined;

const battery = element<HTMLSelectElement>("[data-battery]");
const presetList = element("[data-preset-list]");
const password = element<HTMLButtonElement>("[data-password]");
const login = element<HTMLButtonElement>("[data-login]");

const editPresets = element<HTMLDialogElement>("#edit-presets");
const presetInput = element<HTMLInputElement>('[name="presets"]');
const consent = element<HTMLDialogElement>("#password-consent");

let awake = true;
let running = true;
let presets = [...defaultPresets];

let duration = 0;
let until = 0;
let threshold = "0";
type PermissionSurface = "hero_widget" | "menu_bar";
let pendingPermission: { surface: PermissionSurface; apply: () => void } | undefined;

function render(announce = true) {
  demo.dataset.awake = String(awake);
  element("[data-reopen]").hidden = running;
  cupMenu.trigger.style.visibility = running ? "visible" : "hidden";

  const shortStatus = awake ? "Stays awake" : "Sleeps normally";
  let detail = awake
    ? "Stays awake, even with the lid closed."
    : "Sleeps normally.";

  if (awake && until) {
    detail = `Stays awake until ${timeFormat.format(until)}.`;
  } else if (awake && threshold !== "0" && running) {
    detail = `Stays awake down to ${threshold}% battery.`;
  }

  renderWidget(awake, duration, until, running ? threshold : "0");
  element("[data-menu-status]").textContent = detail;
  element("[data-short-status]").textContent = shortStatus;
  element("[data-control-status]").textContent = awake ? "On" : "Off";
  element("[data-about-status]").textContent = awake ? "On" : "Off";

  element("[data-timer-title]").textContent = until
    ? "Reset Timer For"
    : "Keep Awake For";
  element("[data-no-timer]").hidden = !until;
  battery.value = threshold;

  switches.forEach((control) =>
    control.setAttribute("aria-checked", String(awake)),
  );
  presetList.querySelectorAll<HTMLButtonElement>("button").forEach((button) => {
    button.setAttribute(
      "aria-pressed",
      String(Number(button.dataset.minutes) === duration),
    );
  });

  if (announce) element("[data-announcement]").textContent = detail;
}

function clearTimer() {
  duration = 0;
  until = 0;
}

function toggleSleep(surface: "hero_widget" | "menu_bar" | "desktop_widget" | "control_center") {
  running = true;
  awake = !awake;
  if (!awake) clearTimer();

  render();
  trackDemo(surface, "sleep_toggle", awake ? "prevent_sleep" : "allow_sleep");
}

switches.forEach((control) => {
  const surface = control.closest("#sleepless-menu") ? "menu_bar"
    : control.closest("#control-center") ? "control_center" : "desktop_widget";
  control.addEventListener("click", () => toggleSleep(surface));
});

quickWidget.addEventListener("click", (event) => {
  if (!(event.target instanceof Element) || !event.target.closest("button")) return;
  quickWidget.dataset.tried = "";
  appleDesktop.dismiss();
});
const renderWidget = connectQuickWidget(quickWidget, {
  toggle: () => toggleSleep("hero_widget"),
  chooseDuration(minutes) {
    if (minutes) {
      startTimer(minutes, "hero_widget", "preset");
    } else {
      clearTimer();
      running = true;
      awake = true;
      render();

      trackDemo("hero_widget", "timer", "no_timer");
    }
  },
});

function withPermission(surface: PermissionSurface, apply: () => void) {
  if (password.getAttribute("aria-pressed") === "true") {
    apply();
    return;
  }

  pendingPermission = { surface, apply };
  consent.showModal();
  trackDemo(surface, "permission", "prompted");
}

element("[data-consent]").addEventListener("click", () => {
  password.setAttribute("aria-pressed", "true");
  const pending = pendingPermission;
  pendingPermission = undefined;
  consent.close();

  if (!pending) return;

  trackDemo(pending.surface, "permission", "accepted");
  pending.apply();
});

consent.addEventListener("close", () => {
  if (consent.open || !pendingPermission) return;

  trackDemo(pendingPermission.surface, "permission", "dismissed");
  pendingPermission = undefined;
});

function startTimer(minutes: number, surface: PermissionSurface, value: "preset" | "custom") {
  withPermission(surface, () => {
    running = true;
    duration = minutes;
    until = Date.now() + minutes * 60_000;
    awake = true;

    render();
    trackDemo(surface, "timer", value);
  });
}

presetList.addEventListener("click", (event) => {
  const button = (event.target as HTMLElement).closest<HTMLButtonElement>(
    "[data-minutes]",
  );
  if (button) startTimer(Number(button.dataset.minutes), "menu_bar", "preset");
});

element("[data-no-timer]").addEventListener("click", () => {
  clearTimer();
  render();
  element<HTMLButtonElement>(".menu-heading").focus();
  trackDemo("menu_bar", "timer", "no_timer");
});

battery.addEventListener("change", () => {
  const selected = battery.value;
  battery.value = threshold;

  const apply = () => {
    threshold = selected;
    render();
    trackDemo("menu_bar", "battery_cutoff", selected === "0" ? "off" : `${selected}_percent`);
  };

  if (selected === "0") apply();
  else withPermission("menu_bar", apply);
});

batteryMenu.panel.addEventListener("change", (event) => {
  const input = event.target;
  if (!(input instanceof HTMLInputElement) || input.name !== "battery-mode") return;

  trackDemo("battery_menu", "energy_mode", input.value.toLowerCase().replaceAll(" ", "_"));
});

password.addEventListener("click", () => {
  const enabled = password.getAttribute("aria-pressed") !== "true";
  password.setAttribute("aria-pressed", String(enabled));

  if (!enabled) {
    clearTimer();
    threshold = "0";
    render();
  }

  trackDemo("menu_bar", "permission", enabled ? "enabled" : "disabled");
});

login.addEventListener("click", () => {
  const enabled = login.getAttribute("aria-pressed") !== "true";
  login.setAttribute("aria-pressed", String(enabled));
  trackDemo("menu_bar", "launch_at_login", enabled ? "enabled" : "disabled");
});

demo.querySelectorAll<HTMLButtonElement>("[data-open]").forEach((button) => {
  button.addEventListener("click", () => {
    const dialog = document.getElementById(
      button.dataset.open!,
    ) as HTMLDialogElement;
    if (dialog === editPresets) {
      presetInput.value = presets.join(", ");
      presetInput.setCustomValidity("");
    }

    dialog.showModal();
    if (dialog === editPresets) trackDemo("menu_bar", "timer_presets", "opened");
    else trackDemo("menu_bar", "timer", "custom_opened");
  });
});

demo.querySelectorAll<HTMLButtonElement>("[data-close]").forEach((button) => {
  button.addEventListener("click", () => button.closest("dialog")?.close());
});

element<HTMLFormElement>("[data-custom-form]").addEventListener(
  "submit",
  (event) => {
    event.preventDefault();
    const minutes = element<HTMLInputElement>('[name="minutes"]').valueAsNumber;

    element<HTMLDialogElement>("#custom-timer").close();
    startTimer(minutes, "menu_bar", "custom");
  },
);

presetInput.addEventListener("input", () => presetInput.setCustomValidity(""));
element("[data-defaults]").addEventListener("click", () => {
  presetInput.value = defaultPresets.join(", ");
  presetInput.setCustomValidity("");
  trackDemo("menu_bar", "timer_presets", "reset_to_defaults");
});

element<HTMLFormElement>("[data-presets-form]").addEventListener(
  "submit",
  (event) => {
    event.preventDefault();

    const values = presetInput.value
      .split(",")
      .map((value) => Number(value.trim()));
    const unique = new Set(values);

    if (
      unique.size > 8 ||
      values.some(
        (value) => !Number.isInteger(value) || value < 1 || value > 1440,
      )
    ) {
      presetInput.setCustomValidity(
        "Use up to eight whole-minute durations between 1 and 1440.",
      );
      presetInput.reportValidity();
      return;
    }

    presets = [...unique].sort((a, b) => a - b);
    presetList.replaceChildren(
      ...presets.map((minutes) => {
        const button = document.createElement("button");
        button.type = "button";
        button.className = "menu-row";

        button.dataset.minutes = String(minutes);
        button.textContent = durationLabel(minutes);
        return button;
      }),
    );

    render(false);
    editPresets.close();
    trackDemo("menu_bar", "timer_presets", "saved");
  },
);

const quitDialog = element<HTMLDialogElement>("#quit-confirm");
function quit(keepAwake: boolean) {
  running = false;
  awake = keepAwake;
  clearTimer();

  quitDialog.close();
  setBarMenu();
  render(false);
  element("[data-reopen]").focus();
  trackDemo("menu_bar", "quit", keepAwake ? "keep_awake" : "allow_sleep");
}

element("[data-quit]").addEventListener("click", () => {
  if (awake) quitDialog.showModal();
  else quit(false);
});

quitDialog
  .querySelectorAll<HTMLButtonElement>("[data-quit-mode]")
  .forEach((button) => {
    button.addEventListener("click", () =>
      quit(button.dataset.quitMode === "awake"),
    );
  });

const sizePicker = element<HTMLFieldSetElement>("#control-sizes");
const editControls = element<HTMLButtonElement>("[data-edit-controls]");

editControls.addEventListener("click", () => {
  const editing = sizePicker.hidden;
  sizePicker.hidden = !editing;
  editControls.setAttribute("aria-expanded", String(editing));
  editControls.textContent = editing ? "Done" : "Edit Controls";

  if (editing) sizePicker.querySelector<HTMLInputElement>(":checked")?.focus();
});

sizePicker.addEventListener("change", () => {
  const size = sizePicker.querySelector<HTMLInputElement>(":checked")!.value;
  controlCenter.panel.dataset.size = size;
  trackDemo("control_center", "tile_size", size);
});

const appleDesktop = setupAppleDesktop(demo, {
  sleepIsPrevented: () => awake,
  allowSleep: () => {
    awake = false;
    clearTimer();
    render();
  },
  openSleepless,
});

function setBarMenu(next?: typeof cupMenu) {
  const opened = next !== openBarMenu;

  if (openBarMenu) {
    openBarMenu.panel.hidden = true;
    openBarMenu.trigger.setAttribute("aria-expanded", "false");
  }

  openBarMenu = next;
  hint.textContent = next?.hint ?? desktopHint;
  const preview = next === cupMenu
    ? "menu"
    : next === controlCenter ? "controls" : "widget";
  previewOptions.forEach((button) => {
    button.setAttribute("aria-pressed", String(button.dataset.preview === preview));
  });
  if (!next) return;

  appleDesktop.dismiss();
  next.panel.hidden = false;
  next.trigger.setAttribute("aria-expanded", "true");
  next.panel.querySelector<HTMLElement>("[data-toggle], input:checked")?.focus({ preventScroll: true });

  if (opened && next === cupMenu) trackDemo("menu_bar", "preview_open", "opened");
  if (opened && next === controlCenter) trackDemo("control_center", "preview_open", "opened");
  if (opened && next === batteryMenu) trackDemo("battery_menu", "preview_open", "opened");
}

function openSleepless() {
  if (!running) trackDemo("menu_bar", "reopen", "opened");

  running = true;
  render(false);
  setBarMenu(cupMenu);
}

element("[data-reopen]").addEventListener("click", openSleepless);

previewOptions.forEach((button) => {
  button.addEventListener("click", () => {
    if (button.dataset.preview === "menu") openSleepless();
    else if (button.dataset.preview === "controls") setBarMenu(controlCenter);
    else {
      appleDesktop.dismiss();
      setBarMenu();
      element<HTMLButtonElement>(".desktop-widget").focus({ preventScroll: true });
      trackDemo("desktop_widget", "preview_open", "opened");
    }
  });
});

for (const menu of [cupMenu, batteryMenu, controlCenter]) {
  menu.trigger.addEventListener("click", () => {
    setBarMenu(openBarMenu === menu ? undefined : menu);
  });

  menu.trigger.addEventListener("keydown", (event) => {
    if (event.key !== "ArrowDown") return;

    event.preventDefault();
    setBarMenu(menu);
  });
}

function dismissOutside(event: Event) {
  if (!openBarMenu || !(event.target instanceof Element)) return;

  const { trigger, panel } = openBarMenu;
  if (trigger.contains(event.target) || panel.contains(event.target)) return;
  if (event.target.closest("dialog[open]")) return;

  setBarMenu();
}

document.addEventListener("pointerdown", dismissOutside);
document.addEventListener("focusin", dismissOutside);

demo.addEventListener("keydown", (event) => {
  if (
    event.key !== "Escape" ||
    !openBarMenu ||
    demo.querySelector("dialog[open]")
  )
    return;

  const { trigger } = openBarMenu;
  setBarMenu();
  trigger.focus({ preventScroll: true });
});

function updateClock() {
  element("[data-clock]").textContent = timeFormat.format(Date.now());

  if (until && Date.now() >= until) {
    awake = false;
    clearTimer();
    render();
  }
}

updateClock();
window.setInterval(updateClock, 1000);
