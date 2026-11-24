import { useLanguage } from '@/i18n';

const en = {
  appName: 'Phone Bridge',
  statusConnected: 'Connected to iPhone',
  statusWaiting: 'Waiting for iPhone',
  statusUnpaired: 'Not paired',
  statusStopped: 'Gateway is off',
  statusBluetoothOff: 'Bluetooth is off',
  via: (kind: string): string => (kind === 'ble' ? 'over Bluetooth' : 'over USB (development)'),
  setup: 'Setup',
  permissions: 'Permissions',
  permissionsBody: 'SMS, contacts, call log, phone and nearby devices. Used only to relay them to your paired iPhone.',
  grant: 'Allow',
  granted: 'Allowed',
  battery: 'Battery optimization',
  batteryBody:
    'Let Phone Bridge run in the background. On Samsung: Settings › Apps › Phone Bridge › Battery › Unrestricted, and remove it from Sleeping apps.',
  open: 'Open',
  done: 'Done',
  gateway: 'Gateway',
  gatewayBody: 'Keeps a secure Bluetooth link to your iPhone, even with the screen off.',
  start: 'Turn on',
  stop: 'Turn off',
  pairing: 'Pair iPhone',
  pairingBody: 'On the iPhone, open Phone Bridge, tap Pair Android Phone and scan this code.',
  showCode: 'Show pairing code',
  hideCode: 'Hide code',
  copyLink: 'Copy link',
  copied: 'Copied',
  unpair: 'Unpair iPhone',
  paired: 'iPhone paired',
  audio: 'Call audio',
  audioBody:
    'Talk through the iPhone during calls. Coming next: it uses Wireless debugging (no root) and a test call picks the best method for this phone.',
  logs: 'Activity',
  noLogs: 'Nothing yet',
};

export type GatewayStrings = typeof en;

const fa: GatewayStrings = {
  appName: 'Phone Bridge',
  statusConnected: 'به آیفون وصل است',
  statusWaiting: 'در انتظار آیفون',
  statusUnpaired: 'جفت نشده',
  statusStopped: 'دروازه خاموش است',
  statusBluetoothOff: 'بلوتوث خاموش است',
  via: (kind: string) => (kind === 'ble' ? 'از طریق بلوتوث' : 'از طریق USB (توسعه)'),
  setup: 'راه‌اندازی',
  permissions: 'مجوزها',
  permissionsBody: 'پیامک، مخاطبین، سابقه تماس، تلفن و دستگاه‌های نزدیک. فقط برای رساندن آن‌ها به آیفون جفت‌شده‌ی شما استفاده می‌شوند.',
  grant: 'اجازه',
  granted: 'داده شد',
  battery: 'بهینه‌سازی باتری',
  batteryBody:
    'اجازه دهید Phone Bridge در پس‌زمینه کار کند. در سامسونگ: تنظیمات › برنامه‌ها › Phone Bridge › باتری › نامحدود، و آن را از «برنامه‌های در حالت خواب» خارج کنید.',
  open: 'باز کردن',
  done: 'انجام شد',
  gateway: 'دروازه',
  gatewayBody: 'یک اتصال امن بلوتوثی با آیفون شما نگه می‌دارد، حتی وقتی صفحه خاموش است.',
  start: 'روشن کردن',
  stop: 'خاموش کردن',
  pairing: 'جفت کردن آیفون',
  pairingBody: 'روی آیفون، Phone Bridge را باز کنید، «جفت کردن گوشی اندروید» را بزنید و این کد را اسکن کنید.',
  showCode: 'نمایش کد جفت‌سازی',
  hideCode: 'پنهان کردن کد',
  copyLink: 'کپی لینک',
  copied: 'کپی شد',
  unpair: 'لغو جفت‌سازی آیفون',
  paired: 'آیفون جفت شد',
  audio: 'صدای تماس',
  audioBody:
    'در طول تماس از طریق آیفون صحبت کنید. مرحله‌ی بعد: از «اشکال‌زدایی بی‌سیم» استفاده می‌کند (بدون روت) و یک تماس آزمایشی بهترین روش را برای این گوشی انتخاب می‌کند.',
  logs: 'فعالیت',
  noLogs: 'هنوز چیزی نیست',
};

export function useGatewayStrings(): GatewayStrings {
  return useLanguage() === 'fa' ? fa : en;
}
