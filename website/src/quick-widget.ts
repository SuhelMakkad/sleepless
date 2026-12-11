export const timeFormat = new Intl.DateTimeFormat("en-US", {
  hour: "numeric",
  minute: "2-digit",
});

interface WidgetActions {
  toggle: () => void;
  chooseDuration: (minutes: number) => void;
}

export function connectQuickWidget(root: HTMLElement, actions: WidgetActions) {
  const status = root.querySelector<HTMLElement>("#quick-status")!;
  const toggle = root.querySelector<HTMLButtonElement>("[data-toggle]")!;
  const timers = root.querySelectorAll<HTMLButtonElement>("[data-duration]");

  toggle.addEventListener("click", actions.toggle);
  timers.forEach(button => {
    button.addEventListener("click", () => actions.chooseDuration(Number(button.dataset.duration)));
  });

  return (awake: boolean, duration: number, until: number, threshold = "0") => {
    let summary = awake ? "Awake until turned off" : "Sleeps normally";
    if (awake && until) summary = `Awake until ${timeFormat.format(until)}`;
    else if (awake && threshold !== "0") summary = `Awake down to ${threshold}%`;

    status.textContent = summary;
    toggle.setAttribute("aria-checked", String(awake));
    timers.forEach(button => {
      const selected = awake && Number(button.dataset.duration) === duration;
      button.setAttribute("aria-pressed", String(selected));
    });
  };
}
