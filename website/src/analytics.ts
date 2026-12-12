import { downloadAnalyticsCookie, downloadPath, measurementId } from "./downloads";

type DemoSurface = "hero_widget" | "menu_bar" | "desktop_widget" | "control_center" | "apple_menu"
  | "battery_menu" | "guide_timer" | "guide_battery" | "changelog_timer" | "changelog_battery";
type DemoControl = "preview_open" | "sleep_toggle" | "timer" | "battery_cutoff" | "permission"
  | "launch_at_login" | "timer_presets" | "quit" | "reopen" | "tile_size" | "mac_sleep" | "energy_mode";

type LinkDetails = { link_target: string; link_placement: string };
type AnalyticsEvents = {
  page_view: Record<string, never>;
  section_view: { content_section: string };
  navigation_click: LinkDetails;
  outbound_click: LinkDetails;
  download_click: LinkDetails;
  faq_open: { content_section: string };
  demo_action: { demo_surface: DemoSurface; demo_control: DemoControl; demo_value: string };
};

const campaignKeys = ["utm_source", "utm_medium", "utm_campaign", "utm_id", "utm_content", "utm_term"];

declare global {
  interface Window {
    dataLayer?: unknown[];
  }
}

let send: ((name: keyof AnalyticsEvents, parameters: AnalyticsEvents[keyof AnalyticsEvents]) => void) | undefined;

export function trackDemo(surface: DemoSurface, control: DemoControl, value: string) {
  send?.("demo_action", { demo_surface: surface, demo_control: control, demo_value: value });
}

function track<T extends keyof AnalyticsEvents>(name: T, parameters: AnalyticsEvents[T]) {
  send?.(name, parameters);
}

function pageLocation(url: URL) {
  const page = new URL(url.origin);
  page.pathname = url.pathname;

  for (const key of campaignKeys) {
    const value = url.searchParams.get(key);
    if (value && /^[a-z0-9_.-]{1,100}$/i.test(value)) page.searchParams.set(key, value);
  }

  return page.href;
}

function pageReferrer(referrer: string) {
  if (!referrer) return "";

  const url = new URL(referrer);
  if (url.protocol !== "https:" && url.protocol !== "http:") return "";

  return url.origin === location.origin ? `${url.origin}${url.pathname}` : url.origin;
}

function trackLink(event: MouseEvent) {
  if (!send || event.defaultPrevented || !(event.target instanceof Element)) return;

  const link = event.target.closest<HTMLAnchorElement>("a[href]");
  if (!link || link.closest("[data-analytics-ignore]")) return;

  const target = new URL(link.href);
  if (target.protocol !== "https:" && target.protocol !== "http:") return;

  const link_placement = link.closest<HTMLElement>("[data-analytics-placement]")?.dataset.analyticsPlacement ?? "content";
  const internal = target.origin === location.origin;
  const link_target = internal ? target.pathname + target.hash : target.hostname + target.pathname + target.hash;
  const details = { link_target, link_placement };

  if (internal && target.pathname === downloadPath) track("download_click", details);
  else if (internal) track("navigation_click", details);
  else track("outbound_click", details);
}

export function startAnalytics(site: string) {
  if (!site || location.origin !== new URL(site).origin) return;

  // The download handler can't read a previous opt-out from local storage.
  let declined = false;
  try {
    declined = localStorage.getItem("sleepless-analytics") === "denied";
    const marker = declined ? "; Max-Age=0" : "1; Max-Age=15552000";
    document.cookie = `${downloadAnalyticsCookie}=${marker}; Path=${downloadPath}; SameSite=Lax; Secure`;
  } catch {
    // Browser storage may be unavailable.
  }

  if (declined) return;

  const pageContext = {
    page_location: pageLocation(new URL(location.href)),
    page_referrer: pageReferrer(document.referrer),
  };

  function gtag(..._command: unknown[]) {
    (window.dataLayer ??= []).push(arguments);
  }

  gtag("consent", "default", {
    analytics_storage: "granted",
    ad_storage: "denied",
    ad_user_data: "denied",
    ad_personalization: "denied",
  });

  gtag("set", pageContext);
  gtag("js", new Date());
  gtag("config", measurementId, {
    send_page_view: false,
    allow_google_signals: false,
    allow_ad_personalization_signals: false,
    cookie_domain: "none",
  });

  const script = document.createElement("script");
  script.async = true;
  script.src = `https://www.googletagmanager.com/gtag/js?id=${measurementId}`;
  document.head.append(script);

  send = (name, parameters) => gtag("event", name, { ...pageContext, ...parameters });

  const viewedSections = new Set<Element>();
  const observer = new IntersectionObserver((entries) => {
    for (const { intersectionRatio, target } of entries) {
      if (intersectionRatio < 0.5 || viewedSections.has(target)) continue;

      viewedSections.add(target);
      observer.unobserve(target);
      track("section_view", { content_section: (target as HTMLElement).dataset.analyticsSection! });
    }
  }, { threshold: 0.5 });

  function viewPage() {
    viewedSections.clear();
    track("page_view", {});
    document.querySelectorAll("[data-analytics-section]").forEach((section) => observer.observe(section));
  }

  viewPage();
  window.addEventListener("pageshow", (event) => {
    if (event.persisted) viewPage();
  });

  document.addEventListener("click", trackLink);
  document.addEventListener("auxclick", (event) => {
    if (event.button === 1) trackLink(event);
  });

  document.addEventListener("toggle", (event) => {
    const details = event.target;
    if (!(details instanceof HTMLDetailsElement) || !details.open || !details.dataset.analyticsFaq) return;

    track("faq_open", { content_section: details.dataset.analyticsFaq });
  }, true);
}
