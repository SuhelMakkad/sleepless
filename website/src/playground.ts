import { connectQuickWidget, timeFormat } from "./quick-widget";
import { setupAppleDesktop } from "./apple-desktop";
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
let afterConsent: (() => void) | undefined;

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

function toggleSleep() {
  running = true;
  awake = !awake;
  if (!awake) clearTimer();

  render();
}

switches.forEach((control) => control.addEventListener("click", toggleSleep));

quickWidget.addEventListener("click", (event) => {
  if (!(event.target instanceof Element) || !event.target.closest("button")) return;
  quickWidget.dataset.tried = "";
  appleDesktop.dismiss();
});
const renderWidget = connectQuickWidget(quickWidget, {
  toggle: toggleSleep,
  chooseDuration(minutes) {
    if (minutes) {
      startTimer(minutes);
    } else {
      clearTimer();
      running = true;
      awake = true;
      render();
    }
  },
});

function withPermission(action: () => void) {
  if (password.getAttribute("aria-pressed") === "true") {
    action();
    return;
  }

  afterConsent = action;
  consent.showModal();
}

element("[data-consent]").addEventListener("click", () => {
  password.setAttribute("aria-pressed", "true");
  const apply = afterConsent;
  afterConsent = undefined;
  consent.close();

  apply?.();
});

function startTimer(minutes: number) {
  withPermission(() => {
    running = true;
    duration = minutes;
    until = Date.now() + minutes * 60_000;
    awake = true;

    render();
  });
}

presetList.addEventListener("click", (event) => {
  const button = (event.target as HTMLElement).closest<HTMLButtonElement>(
    "[data-minutes]",
  );
  if (button) startTimer(Number(button.dataset.minutes));
});

element("[data-no-timer]").addEventListener("click", () => {
  clearTimer();
  render();
  element<HTMLButtonElement>(".menu-heading").focus();
});

battery.addEventListener("change", () => {
  const selected = battery.value;
  battery.value = threshold;

  const apply = () => {
    threshold = selected;
    render();
  };

  if (selected === "0") apply();
  else withPermission(apply);
});

password.addEventListener("click", () => {
  const enabled = password.getAttribute("aria-pressed") !== "true";
  password.setAttribute("aria-pressed", String(enabled));

  if (!enabled) {
    clearTimer();
    threshold = "0";
    render();
  }
});

login.addEventListener("click", () => {
  login.setAttribute(
    "aria-pressed",
    String(login.getAttribute("aria-pressed") !== "true"),
  );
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
    startTimer(minutes);
  },
);

presetInput.addEventListener("input", () => presetInput.setCustomValidity(""));
element("[data-defaults]").addEventListener("click", () => {
  presetInput.value = defaultPresets.join(", ");
  presetInput.setCustomValidity("");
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
  controlCenter.panel.dataset.size =
    sizePicker.querySelector<HTMLInputElement>(":checked")!.value;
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
}

function openSleepless() {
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
