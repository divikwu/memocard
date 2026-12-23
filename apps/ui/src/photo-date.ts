// Interpret EXIF as a wall clock. UTC here prevents a viewer's time zone or DST
// from changing the components. Date parsing alone normalizes invalid dates.
export function cameraDate(value?: string) {
  if (!value || !/^(?!0000)\d{4}:\d\d:\d\d \d\d:\d\d:\d\d$/.test(value)) return;
  const iso = value.slice(0, 10).replaceAll(':', '-') + 'T' + value.slice(11);
  const date = new Date(iso + 'Z');
  if (Number.isFinite(+date) && date.toISOString().startsWith(iso)) return date;
}

export function validOffset(value?: string) {
  return value !== undefined && /^[+-]((0\d|1[0-3]):[0-5]\d|14:00)$/.test(value);
}
