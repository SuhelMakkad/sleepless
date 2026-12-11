export const defaultPresets = [30, 60, 120, 240, 480];

export function durationLabel(minutes: number) {
  const hours = Math.floor(minutes / 60);
  const rest = minutes % 60;

  const parts = [];
  if (hours) parts.push(`${hours} ${hours === 1 ? "Hour" : "Hours"}`);
  if (rest) parts.push(`${rest} ${rest === 1 ? "Minute" : "Minutes"}`);

  return parts.join(" ");
}
