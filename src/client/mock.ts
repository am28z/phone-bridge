import type { CallLogEntry, Contact, GatewayStatus, Sms } from './types';

/** Demo data for the simulator and for screenshots. Never shipped as real content. */

interface Person {
  en: string;
  fa: string;
  number: string;
}

const PEOPLE: Person[] = [
  { en: 'Sara Ahmadi', fa: 'سارا احمدی', number: '+989121234567' },
  { en: 'Mom', fa: 'مامان', number: '+989123456789' },
  { en: 'Ali Rezaei', fa: 'علی رضایی', number: '+989351112233' },
  { en: 'Neda Karimi', fa: 'ندا کریمی', number: '+989198887766' },
  { en: 'Office', fa: 'دفتر', number: '+982188776655' },
  { en: 'Reza Mohammadi', fa: 'رضا محمدی', number: '+989301234321' },
  { en: 'Maryam Hosseini', fa: 'مریم حسینی', number: '+989128765432' },
  { en: 'Behnam Jafari', fa: 'بهنام جعفری', number: '+989372223344' },
  { en: 'Dad', fa: 'بابا', number: '+989124445566' },
  { en: 'Zahra Moradi', fa: 'زهرا مرادی', number: '+989156667788' },
];

const MIN = 60_000;
const HOUR = 60 * MIN;
const DAY = 24 * HOUR;

export function mockContacts(lang: 'en' | 'fa'): Contact[] {
  return PEOPLE.map((p, i) => ({
    id: `c${i}`,
    displayName: p[lang],
    phones: [{ number: p.number, label: lang === 'fa' ? 'موبایل' : 'mobile' }],
  }));
}

export function mockMessages(lang: 'en' | 'fa', now = Date.now()): Sms[] {
  const t = (en: string, fa: string) => (lang === 'fa' ? fa : en);
  let n = 0;
  const sms = (
    threadId: string,
    address: string,
    agoMs: number,
    direction: 'in' | 'out',
    body: string,
    read = true,
  ): Sms => ({
    id: `m${n++}`,
    threadId,
    address,
    body,
    timestamp: now - agoMs,
    direction,
    read,
    simSlot: 0,
    status: direction === 'out' ? 'sent' : undefined,
  });
  const [sara, mom, ali, neda] = PEOPLE;
  return [
    sms('t-bank', 'Bank Melli', 3 * MIN, 'in', t(
      'Your verification code is 482913. Do not share it with anyone.',
      'کد تأیید شما: ۴۸۲۹۱۳. این کد را در اختیار دیگران قرار ندهید.',
    ), false),
    sms('t-sara', sara.number, 2 * HOUR, 'in', t('Are we still on for tonight?', 'امشب برنامه سر جاشه؟')),
    sms('t-sara', sara.number, 2 * HOUR - 4 * MIN, 'out', t('Yes! 8pm at the usual place 🙂', 'آره! ساعت ۸ همون‌جای همیشگی 🙂')),
    sms('t-sara', sara.number, 25 * MIN, 'in', t(
      'Perfect. I will bring the tickets.',
      'عالیه. بلیت‌ها رو من میارم.',
    ), false),
    sms('t-mom', mom.number, DAY + 3 * HOUR, 'in', t('Call me when you are free', 'هر وقت وقت کردی بهم زنگ بزن')),
    sms('t-mom', mom.number, DAY + 2 * HOUR, 'out', t('Will do, love you', 'چشم، دوستت دارم')),
    sms('t-ali', ali.number, 3 * DAY, 'out', t('Sent you the files', 'فایل‌ها رو فرستادم')),
    sms('t-ali', ali.number, 3 * DAY - 20 * MIN, 'in', t('Got them, thanks!', 'رسید، مرسی!')),
    sms('t-neda', neda.number, 9 * DAY, 'in', t('Happy birthday! 🎉', 'تولدت مبارک! 🎉')),
    sms('t-op', 'Irancell', 12 * DAY, 'in', t(
      'Your 10 GB package has been activated.',
      'بسته ۱۰ گیگابایتی شما فعال شد.',
    )),
  ];
}

export function mockCallLog(now = Date.now()): CallLogEntry[] {
  const [sara, mom, ali, neda, office, reza, maryam] = PEOPLE;
  let n = 0;
  const call = (
    number: string,
    agoMs: number,
    kind: CallLogEntry['kind'],
    durationSec = 0,
  ): CallLogEntry => ({ id: `l${n++}`, number, timestamp: now - agoMs, durationSec, kind, simSlot: 0 });
  return [
    call(sara.number, 40 * MIN, 'missed'),
    call(mom.number, 3 * HOUR, 'outgoing', 312),
    call('+989139990011', 5 * HOUR, 'incoming', 45),
    call(office.number, DAY + HOUR, 'incoming', 128),
    call(ali.number, DAY + 5 * HOUR, 'missed'),
    call(reza.number, 2 * DAY, 'outgoing', 600),
    call(neda.number, 4 * DAY, 'rejected'),
    call(maryam.number, 8 * DAY, 'incoming', 75),
  ];
}

export function mockGateway(): GatewayStatus {
  return {
    deviceName: 'Galaxy Note10+',
    batteryPercent: 82,
    charging: false,
    sims: [{ slot: 0, carrierName: 'MCI', signalLevel: 3, networkType: '4G' }],
    hotspotEnabled: false,
  };
}
