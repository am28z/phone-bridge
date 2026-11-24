import type { Language } from '.';

const DAY = 86_400_000;

function locale(lang: Language) {
  return lang === 'fa' ? 'fa-IR' : 'en-US';
}

function startOfDay(t: number) {
  const d = new Date(t);
  d.setHours(0, 0, 0, 0);
  return d.getTime();
}

/** Formats a timestamp the way Messages and Phone do: time today, "Yesterday", weekday, then date. */
export function formatListDate(t: number, lang: Language, yesterday: string, now = Date.now()): string {
  const days = Math.round((startOfDay(now) - startOfDay(t)) / DAY);
  if (days <= 0) return formatTime(t, lang);
  if (days === 1) return yesterday;
  if (days < 7) return new Intl.DateTimeFormat(locale(lang), { weekday: 'long' }).format(t);
  return new Intl.DateTimeFormat(locale(lang), { year: '2-digit', month: 'numeric', day: 'numeric' }).format(t);
}

export function formatTime(t: number, lang: Language): string {
  return new Intl.DateTimeFormat(locale(lang), { hour: 'numeric', minute: '2-digit' }).format(t);
}

/** Thread separators: "Today 9:41", "Yesterday 18:02", "Monday 10:00", "12 Mar 2026 at 10:00". */
export function formatThreadStamp(t: number, lang: Language, today: string, yesterday: string, now = Date.now()) {
  const days = Math.round((startOfDay(now) - startOfDay(t)) / DAY);
  const time = formatTime(t, lang);
  if (days <= 0) return `${today} ${time}`;
  if (days === 1) return `${yesterday} ${time}`;
  if (days < 7) {
    return `${new Intl.DateTimeFormat(locale(lang), { weekday: 'long' }).format(t)} ${time}`;
  }
  return new Intl.DateTimeFormat(locale(lang), { dateStyle: 'medium', timeStyle: 'short' }).format(t);
}

export function formatNumber(n: number, lang: Language): string {
  return new Intl.NumberFormat(locale(lang)).format(n);
}

export function formatDuration(sec: number, lang: Language): string {
  const m = Math.floor(sec / 60);
  const s = sec % 60;
  const text = `${m}:${String(s).padStart(2, '0')}`;
  return lang === 'fa' ? text.replace(/\d/g, (d) => '۰۱۲۳۴۵۶۷۸۹'[Number(d)]) : text;
}
