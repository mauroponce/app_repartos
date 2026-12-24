export function operationalDateIsCurrent(date, timeZone, now = Date.now()) {
  if (!date || !timeZone) return false
  try {
    const parts = new Intl.DateTimeFormat("en-CA", { timeZone, year: "numeric", month: "2-digit", day: "2-digit" }).formatToParts(new Date(now))
    const value = (type) => parts.find((part) => part.type === type)?.value
    return `${value("year")}-${value("month")}-${value("day")}` === date
  } catch (_error) { return false }
}
