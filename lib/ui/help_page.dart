import 'package:material_ui/material_ui.dart';

import 'theme.dart';
import '../l10n/l10n.dart';

class _Item {
  final IconData icon;
  final Color color;
  final String title;
  final String body;
  const _Item(this.icon, this.color, this.title, this.body);
}

List<_Item> get _guide => [
  _Item(Icons.add_circle_outline_rounded, Neon.cyan, tr('شروع یک دانلود ساده'),
      tr('روی دکمه‌ی + وسط نوار پایین صفحه بزن، لینک را در فیلد URL وارد کن، در صورت نیاز تعداد رشته و محل ذخیره را تغییر بده و روی «Start» بزن. اگر فقط بخواهی به صف اضافه شود، «Queue» را بزن.')),
  _Item(Icons.content_paste_rounded, Neon.cyan, tr('چسباندن سریع از کلیپ‌بورد'),
      tr('وقتی لینکی را کپی می‌کنی و به اپ برمی‌گردی، یک پیشنهاد دانلود ظاهر می‌شود. با یک ضربه می‌توانی همان‌جا دانلود را شروع کنی یا به صف اضافه کنی.')),
  _Item(Icons.live_tv_rounded, Neon.cyan, tr('دانلود ویدیوی استریم (HLS)'),
      tr('اگر لینک شامل m3u8. باشد، حالت HLS به‌طور خودکار انتخاب می‌شود. کافی است Start را بزنی؛ بقیه‌ی کار به‌صورت خودکار انجام می‌شود و یک فایل واحد قابل پخش به دست می‌آید.')),
  _Item(Icons.travel_explore_rounded, Neon.cyan, tr('استفاده از استخراج‌کننده لینک'),
      tr('روی آیکن استخراج لینک در نوار بالای صفحه (یا «استخراج لینک» در منوی کناری) بزن، آدرس صفحه را وارد کن و روی «Scrape Links» بزن. از لیست نتایج، لینک‌های دلخواه را انتخاب و دانلود یا به صف اضافه کن.')),
  _Item(Icons.language_rounded, Neon.cyan, tr('استفاده از مرورگر داخلی'),
      tr('از منوی کناری وارد بخش «Browser» شو. هر سایتی را باز کن؛ وقتی فایلی قابل‌دانلود تشخیص داده شود، نشانه‌ای (badge) ظاهر می‌شود. روی آن بزن تا لیست فایل‌های پیداشده را ببینی و دانلود کنی.')),
  _Item(Icons.tab_rounded, Neon.cyan, tr('مرورگر چندتب'),
      tr('با دکمه‌ی + در نوار تب‌ها یک تب جدید باز کن؛ برای جابه‌جایی روی تب بزن و برای بستن روی × همان تب بزن. هر تب صفحه، آدرس و فایل‌های پیداشده‌ی خودش را دارد.')),
  _Item(Icons.schedule_rounded, Neon.cyan, tr('زمان‌بندی دانلودها'),
      tr('هنگام افزودن دانلود، بخش Schedule را باز کن و تاریخ/ساعت شروع را تعیین کن، یا در Settings یک بازه‌ی زمانی پیش‌فرض برای همه‌ی دانلودها تنظیم کن.')),
  _Item(Icons.wifi_rounded, Neon.cyan, tr('محدودیت شبکه (فقط وای‌فای / فقط دیتا)'),
      tr('در Settings بخش «شبکه» می‌توانی دانلود را فقط به وای‌فای یا فقط به دیتای موبایل محدود کنی. با شبکه‌ی نامناسب، دانلودها مکث می‌کنند و با برگشتن شبکه‌ی مجاز خودکار ادامه می‌یابند.')),
  _Item(Icons.vpn_lock_rounded, Neon.cyan, tr('استفاده از پروکسی و هدرهای سفارشی'),
      tr('در بخش «Advanced Options» پنجره‌ی افزودن دانلود، پروکسی، کوکی، هدر و User-Agent دلخواه را وارد کن. این تنظیمات فقط روی همان دانلود اعمال می‌شود.')),
  _Item(Icons.lock_rounded, Neon.cyan, tr('ورود با نام کاربری و رمز'),
      tr('برای سایت یا سرور FTP که ورود می‌خواهد، در «Advanced Options» پنجره‌ی افزودن دانلود نام کاربری و رمز را بنویس؛ یا آن‌ها را در خود لینک بگذار: https://user:pass@example.com/file.zip. رمز در لینک ذخیره نمی‌شود.')),
  _Item(Icons.share_rounded, Neon.cyan, tr('افزودن تورنت یا مگنت'),
      tr('از منوی کناری وارد بخش «Torrent» شو. فایل torrent. را انتخاب کن یا لینک مگنت را بچسبان، فایل‌های دلخواه را تیک بزن و دانلود را شروع کن.')),
  _Item(Icons.cloud_download_rounded, Neon.cyan, tr('دانلود از FTP'),
      tr('لینک ftp:// را مثل بقیه‌ی لینک‌ها وارد کن؛ اگر سرور نیاز به ورود دارد، نام کاربری و رمز را در «Advanced Options» بنویس یا مستقیم در لینک بگذار: ftp://user:pass@host/file.zip. دانلود FTP هم چندرشته‌ای و قابل ادامه است.')),
  _Item(Icons.wifi_rounded, Neon.cyan, tr('ارسال لینک از کامپیوتر'),
      tr('از منوی کناری وارد «Remote Server» شو و سرور را روشن کن. آدرس نمایش‌داده‌شده را در مرورگر کامپیوتر (در همان وای‌فای گوشی) باز کن و لینک‌ها را مستقیم به گوشی بفرست.')),
  _Item(Icons.bar_chart_rounded, Neon.cyan, tr('مشاهده آمار و تاریخچه'),
      tr('بخش «Analytics» در منوی کناری، آمار کلی، نمودار ماهانه، توزیع ساعتی دانلودها و تاریخچه‌ی اخیر را نمایش می‌دهد.')),
  _Item(Icons.settings_rounded, Neon.cyan, tr('تنظیم پیش‌فرض‌های اپ'),
      tr('از منوی کناری وارد «Settings» شو تا مقادیر پیش‌فرض رشته، پوشه‌ی ذخیره، تعداد دانلود همزمان، پروکسی، سرعت محدود و بازه‌ی زمانی را تنظیم کنی.')),
  _Item(Icons.delete_outline_rounded, Neon.cyan, tr('مدیریت دانلودها (حذف، توقف، ادامه)'),
      tr('با نگه‌داشتن انگشت روی یک دانلود، حالت انتخاب چندتایی فعال می‌شود. هر دانلود را می‌توانی متوقف، حذف (با یا بدون فایل) یا دوباره تلاش کنی.')),
  _Item(Icons.filter_list_rounded, Neon.cyan, tr('فیلتر دانلودها با نوار پایین'),
      tr('با زبانه‌های نوار شناور پایین صفحه بین «همه»، «در جریان»، «کامل‌شده» و «ناموفق» جابه‌جا شو.')),
  _Item(Icons.category_rounded, Neon.cyan, tr('فیلتر بر اساس نوع فایل و زمان'),
      tr('دکمه‌ی فیلتر در نوار بالا پنلی باز می‌کند: بخش «دسته‌بندی» دانلودها را بر اساس نوع فایل (آرشیو، برنامه، ویدیو، موزیک، عکس، اسناد، تورنت و بقیه) و بخش «زمان» بر اساس زمان افزودن (امروز، دیروز، ۷ روز، ۳۰ روز و ۳۶۵ روز اخیر) جدا می‌کند. عدد کنار هر گزینه تعداد دانلودهاست. فیلترهای فعال بالای لیست نشان داده می‌شوند؛ با × یا ضربه‌ی دوباره روی گزینه‌ی فعال برداشته می‌شوند.')),
  _Item(Icons.search_rounded, Neon.cyan, tr('جستجو در دانلودها'),
      tr('دکمه‌ی ذره‌بین در نوار بالا کادر جستجو را باز می‌کند؛ با تایپ، لیست بر اساس نام فایل فیلتر می‌شود. با × کادر بسته و جستجو پاک می‌شود.')),
  _Item(Icons.notifications_off_rounded, Neon.cyan, tr('هشدار خاموش بودن اعلان‌ها'),
      tr('اگر اعلان‌های برنامه (یا کانال پیشرفت دانلود) در تنظیمات گوشی خاموش باشد، بالای لیست هشداری نمایش داده می‌شود؛ «روشن کردن» را بزن تا صفحه‌ی تنظیمات اعلان برنامه باز شود.')),
  _Item(Icons.upload_file_rounded, Neon.cyan, tr('وارد کردن لینک از فایل متنی'),
      tr('در تنظیمات، «وارد کردن لینک از فایل متنی» را بزن و یک فایل txt. انتخاب کن. همه‌ی لینک‌های http، https، ftp و magnet پیدا می‌شوند؛ لینک‌های دلخواه را تیک بزن و «شروع» یا «افزودن به صف» را بزن.')),
  _Item(Icons.notifications_active_rounded, Neon.cyan, tr('کنترل دانلود از نوار اعلان'),
      tr('هنگام دانلود فقط یک اعلان در نوار اعلان گوشی هست: برای یک دانلود، نوار پیشرفت، سرعت، درصد و زمان باقی‌مانده با دکمه‌های مکث/ادامه و لغو؛ برای چند دانلود، پیشرفت کلی با «مکث همه» و «ادامه همه». با ضربه روی اعلان پایان دانلود، فایل باز می‌شود.')),
  _Item(Icons.palette_rounded, Neon.cyan, tr('زبان، پوسته و پس‌زمینه'),
      tr('در تنظیمات زبان برنامه (فارسی، English، العربية، 简体中文)، پوسته (نئون تیره، Material You، شیشه‌ی مایع) و رنگ پس‌زمینه را انتخاب کن؛ تغییرات فوراً اعمال می‌شوند.')),
];

List<_Item> get _features => [
  _Item(Icons.speed_rounded, Neon.cyan, tr('دانلود چند-رشته‌ای'),
      tr('فایل به چند بخش تقسیم و همزمان دانلود می‌شود تا سرعت دانلود به‌خصوص روی اینترنت پرسرعت چند برابر شود. تعداد رشته‌ها از تنظیمات قابل تغییر است.')),
  _Item(Icons.layers_rounded, Neon.purple, tr('دانلود محدوده‌ای (ادامه دانلود)'),
      tr('فقط بخش‌های ناقص فایل دوباره دانلود می‌شوند. اگر دانلود به هر دلیلی قطع شد، نئون دانلود از همان نقطه ادامه می‌دهد، نه از صفر.')),
  _Item(Icons.sync_rounded, Neon.green, tr('ذخیره خودکار نشست'),
      tr('پیشرفت دانلود به‌صورت خودکار ذخیره می‌شود. حتی با بستن اپ یا ریستارت گوشی، دانلودها از همان جا ادامه پیدا می‌کنند.')),
  _Item(Icons.library_add_rounded, Neon.orange, tr('صف دانلود هوشمند'),
      tr('چند دانلود را با هم به صف اضافه کن؛ نئون دانلود خودش مدیریت می‌کند که چند مورد همزمان اجرا شوند و بقیه در صف منتظر بمانند.')),
  _Item(Icons.av_timer_rounded, Neon.pink, tr('محدودیت سرعت'),
      tr('برای اینکه اینترنت بقیه‌ی برنامه‌ها کند نشود، سقف سرعت کل دانلودها را از تنظیمات تعیین کن.')),
  _Item(Icons.memory_rounded, Neon.purple, tr('بافر تطبیقی'),
      tr('مصرف حافظه بر اساس سرعت دانلود تنظیم می‌شود؛ بافر کوچک برای اتصال کند و بافر بزرگ برای اتصال سریع — برای روان ماندن گوشی.')),
  _Item(Icons.live_tv_rounded, Neon.green, tr('دانلود استریم HLS'),
      tr('دانلود ویدیوهای استریمی با فرمت HLS (پلی‌لیست m3u8.). همه‌ی بخش‌های ویدیو دانلود و در یک فایل واحد ادغام می‌شوند تا آفلاین قابل تماشا باشد.')),
  _Item(Icons.vpn_lock_rounded, Neon.orange, tr('پشتیبانی از پروکسی'),
      tr('دانلودها را از طریق پروکسی HTTP یا SOCKS5 عبور بده. می‌توانی برای هر دانلود پروکسی جدا تعیین کنی یا یک پروکسی پیش‌فرض برای همه.')),
  _Item(Icons.verified_rounded, Neon.cyan, tr('بررسی صحت فایل (Checksum)'),
      tr('بعد از پایان دانلود، صحت و سلامت فایل به‌صورت خودکار بررسی می‌شود (MD5، SHA-1، SHA-256، SHA-512) تا مطمئن شوی فایل خراب یا دستکاری‌شده نیست.')),
  _Item(Icons.schedule_rounded, Neon.purple, tr('زمان‌بند دانلود'),
      tr('یک بازه‌ی زمانی برای اجرای دانلودها تعیین کن — مثلاً فقط شب‌ها وقتی خواب هستی. خارج از این بازه دانلودها مکث می‌کنند و خودکار ادامه می‌یابند.')),
  _Item(Icons.travel_explore_rounded, Neon.green, tr('استخراج‌کننده لینک'),
      tr('همه‌ی لینک‌های قابل‌دانلود یک صفحه‌ی وب را استخراج کن. فقط آدرس صفحه را بده و نئون دانلود فایل‌های مدیا، اسناد و سایر محتوای قابل‌دانلود را پیدا می‌کند.')),
  _Item(Icons.cookie_rounded, Neon.orange, tr('کوکی و هدر سفارشی'),
      tr('کوکی و هدر HTTP دلخواه به دانلودها اضافه کن — مناسب برای سایت‌هایی که نیاز به ورود دارند یا برای شبیه‌سازی یک مرورگر خاص.')),
  _Item(Icons.public_rounded, Neon.purple, tr('آرشیو وب (مشاهده آفلاین صفحات)'),
      tr('کل یک وب‌سایت را برای مشاهده‌ی آفلاین ذخیره کن — همراه با HTML، CSS، جاوااسکریپت و تصاویر. می‌توانی فقط یک صفحه یا کل سایت تا چند هزار صفحه را ذخیره کنی.')),
  _Item(Icons.wifi_rounded, Neon.green, tr('سرور دانلود ریموت'),
      tr('گوشی‌ات را به یک وب‌سرور کوچک تبدیل کن. آدرس را در مرورگر کامپیوتر (در همان وای‌فای) باز کن و هر لینک دانلودی را مستقیم به گوشی بفرست.')),
  _Item(Icons.share_rounded, Neon.orange, tr('پشتیبانی از تورنت و مگنت'),
      tr('فایل‌های تورنت و لینک‌های مگنت را دانلود کن. نئون دانلود به peerها متصل می‌شود، قطعات را موازی دانلود می‌کند و فایل نهایی را می‌سازد. انتخاب فایل‌ها هم امکان‌پذیر است.')),
  _Item(Icons.bar_chart_rounded, Neon.cyan, tr('آنالیتیکس دانلود'),
      tr('تاریخچه‌ی دانلودها و آمار مفید را ببین: حجم کل دانلودشده، میانگین و بیشینه‌ی سرعت، درصد موفقیت و حتی ساعت‌هایی که بیشتر دانلود می‌کنی.')),
  _Item(Icons.language_rounded, Neon.purple, tr('مرورگر داخلی'),
      tr('یک مرورگر کامل داخل اپ. هر سایتی را باز کن؛ نئون دانلود به‌طور خودکار فایل‌های قابل‌دانلود (ویدیو، موزیک، سند و…) را تشخیص می‌دهد و اعلان می‌دهد.')),
  _Item(Icons.content_paste_rounded, Neon.green, tr('تشخیص خودکار کلیپ‌بورد'),
      tr('لینک‌های کپی‌شده در کلیپ‌بورد به‌صورت خودکار شناسایی می‌شوند. اگر چند لینک کپی کنی، یک پنجره برای انتخاب کدام‌ها باز می‌شود.')),
  _Item(Icons.folder_copy_rounded, Neon.orange, tr('تشخیص فایل تکراری'),
      tr('قبل از دانلود بررسی می‌شود که فایل از قبل وجود دارد یا نه. در صورت تکراری بودن می‌توانی تغییر نام بدهی، فایل قبلی را جای‌گزین کنی یا دانلود را رد کنی.')),
  _Item(Icons.qr_code_2_rounded, Neon.cyan, tr('تولید QR Code'),
      tr('برای هر لینک دانلود می‌توانی QR Code تولید کنی و با اسکن آن، دانلود را روی دستگاه دیگر شروع کنی.')),
  _Item(Icons.tab_rounded, Neon.purple, tr('مرورگر چندتب'),
      tr('چند صفحه را همزمان در تب‌های جداگانه باز کن؛ هر تب تاریخچه، فایل‌های پیداشده و نشان دانلود خودش را دارد و با جابه‌جایی تب، صفحه دوباره بارگذاری نمی‌شود.')),
  _Item(Icons.cloud_download_rounded, Neon.cyan, tr('پشتیبانی از FTP'),
      tr('دانلود مستقیم از سرورهای FTP با ورود نام کاربری و رمز، چندرشته‌ای و قابل ادامه — مثل دانلودهای HTTP.')),
  _Item(Icons.lock_rounded, Neon.orange, tr('ورود با نام کاربری و رمز (Basic Auth)'),
      tr('برای دانلود از سایت‌ها و سرورهایی که ورود می‌خواهند، نام کاربری و رمز را برای هر دانلود جداگانه وارد کن؛ یا آن‌ها را در خود لینک بگذار.')),
  _Item(Icons.wifi_rounded, Neon.green, tr('دانلود فقط با وای‌فای / دیتا'),
      tr('در تنظیمات انتخاب کن دانلودها فقط با وای‌فای انجام شوند، فقط با دیتای موبایل، یا با هر شبکه‌ای. با عوض شدن شبکه، دانلودها خودکار مکث و ادامه می‌یابند.')),
  _Item(Icons.https_rounded, Neon.green, tr('ارتقای خودکار به HTTPS'),
      tr('وقتی لینکی با http وارد می‌کنی، نئون دانلود اول نسخه‌ی https همان لینک را امتحان می‌کند و فقط وقتی سرور https ندارد به http برمی‌گردد؛ پس دانلودها هر وقت ممکن است رمزنگاری‌شده انجام می‌شوند.')),
];

class HelpPage extends StatelessWidget {
  const HelpPage({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    Widget header(String t) => Padding(
          padding: const EdgeInsets.fromLTRB(4, 22, 4, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(t, style: TextStyle(color: p.muted, fontSize: 13)),
            const SizedBox(height: 12),
            const Divider(),
          ]),
        );
    Widget row(int i, _Item it, {bool guide = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                NeonTile(it.icon, it.color, size: 52),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(it.title, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: p.text)),
                    const SizedBox(height: 6),
                    Text(it.body, style: TextStyle(fontSize: 14, height: 1.75, color: p.muted)),
                  ]),
                ),
                const SizedBox(width: 10),
                Text((i + 1).toString().padLeft(2, '0'),
                    style: TextStyle(fontSize: 13, color: guide ? Neon.cyan.withValues(alpha: .55) : p.muted.withValues(alpha: .35))),
              ]),
            ),
            const Divider(),
          ]),
        );
    return ListView(padding: const EdgeInsets.fromLTRB(18, 0, 18, 40), children: [
      header(tr('راهنمای استفاده')),
      for (var i = 0; i < _guide.length; i++) row(i, _guide[i], guide: true),
      header(tr('امکانات')),
      for (var i = 0; i < _features.length; i++) row(i, _features[i]),
    ]);
  }
}
