const DEFAULT_COUNTRY_CODE = '98';

/** Normalizes a dialable string to E.164. Alphanumeric sender IDs are returned unchanged. */
export function toE164(raw: string): string {
  const trimmed = raw.trim();
  if (/[a-zA-Z]/.test(trimmed)) return trimmed;
  let digits = trimmed.replace(/[^\d+]/g, '');
  if (digits.startsWith('00')) digits = `+${digits.slice(2)}`;
  if (digits.startsWith('+')) return digits;
  if (digits.startsWith('0') && digits.length >= 10) {
    return `+${DEFAULT_COUNTRY_CODE}${digits.slice(1)}`;
  }
  if (digits.startsWith(DEFAULT_COUNTRY_CODE) && digits.length === 12) return `+${digits}`;
  return digits;
}

/** Formats an E.164 number for display, e.g. +98 912 345 6789. */
export function formatPhone(raw: string): string {
  const e164 = toE164(raw);
  if (!e164.startsWith('+')) return e164;
  const m = /^\+98(\d{3})(\d{3})(\d{4})$/.exec(e164);
  if (m) return `+98 ${m[1]} ${m[2]} ${m[3]}`;
  const us = /^\+1(\d{3})(\d{3})(\d{4})$/.exec(e164);
  if (us) return `+1 (${us[1]}) ${us[2]}-${us[3]}`;
  return e164;
}

/** Wraps left-to-right text so it keeps its order inside right-to-left UI. */
export function ltr(text: string): string {
  return `⁦${text}⁩`;
}

/** Extracts a one-time code (4-8 digits, Latin or Persian) from an SMS body. */
export function extractOtp(body: string): string | null {
  const normalized = body.replace(/[۰-۹]/g, (d) => String('۰۱۲۳۴۵۶۷۸۹'.indexOf(d)));
  const hint = /(code|otp|password|رمز|کد|verification|تایید|تأیید)/i.test(normalized);
  if (!hint) return null;
  const match = /(?<!\d)(\d{4,8})(?!\d)/.exec(normalized);
  return match ? match[1] : null;
}
