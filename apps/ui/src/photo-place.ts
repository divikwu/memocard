// Keep IPTC names intact: "Near East Side" and "Bay Area" can be proper names.
export function photoPlace(city?: string, detail?: string) {
  if (!city || !detail) return detail || city;
  if (city.toLowerCase() === detail.toLowerCase()) return detail;
  const label = /\p{Script=Han}/u.test(city + detail) ? city + ' · ' + detail : detail + ', ' + city;
  return label.length <= 256 ? label : detail;
}
