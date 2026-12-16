// Fox Cube: Narmeset on a Waveshare ESP32-S3-LCD-1.3 (240 x 240 ST7789, often in a prism cube).
//
// Plug it into the Mac with USB. Fox Buddy (or cube/cube_link.py) sends it what the desktop fox is doing,
// one line at a time:
//   s <mood>     show a mood, round and round (idle, working, alert, done, waiting, night, letter, boombox...)
//   e <clip>     play a clip once, then back to the mood (a gag, a stretch, waking up, a phone buzzing...).
//                "tap_disco_working" finds "tap_disco": the cube has one version of each, not one per mood
//   h <seconds>  heartbeat (seconds since local midnight); with none for a minute he goes back to idle, dimmed
//   b <10-100>   daytime brightness (night and offline are a share of it), remembered
//   orient <r> <m>  rotation 0-3 and mirror 0/1 (left-right), remembered across restarts
//   nudge <dx> <dy> move him by that many pixels (right and down are positive), remembered too
//   (Whole words, because Fox Buddy's helper speaks the old Lump protocol, where "o" and "n" mean other things.)
//   ?            answers "fox cube ready <rotation> <mirror> <nudge x> <nudge y> <brightness>" (so the Mac
//                knows it found the cube, not some other USB gadget, and how it's set up), then
//                "frames <count>" (0: the animations haven't been put on it yet) and the Wi-Fi line below
//
// Wi-Fi (the same lines, over the network): it joins whichever saved network it can see (2.4 GHz only),
// calls itself foxcube.local, and listens on TCP port 4211. The first line from the Mac must be
// "auth <token>"; anything else, or the wrong token, and it hangs up. The token is made on the cube the
// first time it starts and only ever handed out over USB, so pairing means plugging it in once.
// Over USB only (refused over the network):
//   token                  answers "token <32 hex digits>"
//   wifi add <ssid> <pw>   both in hex (so spaces and anything else survive); remembers up to 4 networks
//   wifi forget <ssid>     (hex) / wifi clear: forgets one, or all
// While he's asleep (idle or night), he curls up at half size at the bottom with the clock above him and
// the weather under it (the Mac sends both; Fox Cube in the fox's menu turns them on and off):
//   t <unix time> <offset from UTC, seconds> <24-hour: 0/1>   the time (sent every ten minutes; it keeps going)
//   t off
//   w <temperature> <sun|moon|partsun|partmoon|cloud|fog|rain|snow|storm> <high> <low>   (hidden after 3 hours)
//   w off
// With his boombox out, the song that's playing scrolls along under him (the Mac sends it when it changes):
//   m <title - artist, in hex>    (plain ASCII)
//   m off
// New animations, over either (meant for the network: tens of seconds instead of many minutes over USB):
//   fbegin <size>          stops him, wipes the start of the data area (so a half-finished copy shows
//                          "No animations yet", not a mess); answers "fok begin <room>"
//   fsum <offset> <length> answers "fsum <offset> <md5>" of what's there now (the Mac skips pieces that match)
//   fput <offset> <length> then exactly <length> bytes (at most 32 KB, offset a multiple of 4 KB); "fok <offset>"
//   fend                   loads them and answers "frames <count>" (the Mac sends the first piece last)
// Over either: whenever Wi-Fi changes, and after "?", it says "wifi off 0" (nothing saved),
// "wifi searching <saved>", or "wifi on <saved> <ip> <ssid in hex>".
//
// His animations aren't in this program: they're cube/frames.bin (made by cube/make_frames.py), which
// cube/flash.sh writes into the board's data area. So the program stays small and quick to send, and
// there's room for everything the desktop fox plays.
//
// Arduino IDE settings (Tools menu): board "ESP32S3 Dev Module", USB CDC On Boot: Disabled (the USB-C port
// is a CH343 USB-serial chip on UART0, not the ESP32's own USB),
// Flash Size: 16MB (128Mb), Partition Scheme: 16M Flash (3MB APP/9.9MB FATFS), PSRAM: OPI PSRAM (not required). Libraries: "GFX Library for Arduino" (Arduino_GFX) and "JPEGDEC".
// Build with Sketch > Export Compiled Binary, then put it on the board with cube/flash.sh (see cube/README.md).

#include <Arduino_GFX_Library.h>
#include <JPEGDEC.h>
#include <esp_heap_caps.h>
#include <Preferences.h>
#include <esp_partition.h>
#include <WiFi.h>
#include <ESPmDNS.h>
#include <MD5Builder.h>
#include "font.h"

// The USB-C port reaches the ESP32 through a CH343 USB-serial chip on UART0, not the chip's own USB.
// With "USB CDC On Boot" enabled, Serial means the chip's own USB (which goes nowhere here) and UART0 is
// Serial0; disabled, Serial is UART0. LINK is UART0 either way, so that setting no longer matters.
#if ARDUINO_USB_CDC_ON_BOOT
#define LINK Serial0
#else
#define LINK Serial
#endif

// The board's wiring (from Waveshare's demo for the ESP32-S3-LCD-1.3). If the screen stays dark, check
// the backlight pin first: some revisions of Waveshare's own examples say GPIO 4 instead of 20.
#define PIN_LCD_SCK  40
#define PIN_LCD_MOSI 41
#define PIN_LCD_CS   39
#define PIN_LCD_DC   38
#define PIN_LCD_RST  42
#define PIN_LCD_BL   20

#define BRIGHT_DAY     100      // percent
#define BRIGHT_NIGHT    25
#define BRIGHT_OFFLINE  40
#define OFFLINE_AFTER_MS 60000  // no word from the Mac for this long: he's on his own

Arduino_DataBus *bus = new Arduino_ESP32SPI(PIN_LCD_DC, PIN_LCD_CS, PIN_LCD_SCK, PIN_LCD_MOSI, GFX_NOT_DEFINED);
// 240 x 240 ST7789: an IPS panel (colours inverted), with the usual 80-row offset when it's turned upside down.
// Which way up he is depends on how the screen sits under the prism, so it's set from the Mac
// (python3 cube/cube_link.py --orient) and remembered: rotation 0-3, and a left-right mirror.
Arduino_GFX *gfx = new Arduino_ST7789(bus, PIN_LCD_RST, 0 /* rotation */, true /* IPS */, 240, 240, 0, 0, 0, 80);
Preferences prefs;
static int rotation = 0;
static bool mirrorX = false;
static int nudgeX = 0, nudgeY = 0;
static int dayLevel = BRIGHT_DAY;           // the user's brightness; night and offline scale from it

JPEGDEC jpeg;
#define FRAME_SIZE 240
static uint16_t *frameBuf = nullptr;              // a whole frame, pushed to the screen in one go (no tearing)
static uint8_t jpgBuf[48 * 1024];                 // one frame's JPEG, read from the data area

// frames.bin (see cube/make_frames.py): a header, the clips, where each frame is, then the JPEGs.
struct Clip { char name[24]; uint8_t kind, fps; uint8_t pad[2]; uint32_t first, count; };   // kind 1: plays once; fps 0: the file's
struct FrameRef { uint32_t offset, length; };
static const esp_partition_t *store = nullptr;
static Clip *clips = nullptr;
static FrameRef *frames = nullptr;
static uint16_t clipCount = 0, fps = 12;
static uint32_t frameCount = 0;

// ---- Wi-Fi ----
#define MAX_NETS 4
#define WIFI_PORT 4211
WiFiServer server(WIFI_PORT);
WiFiClient client;
static bool clientAuthed = false;
static uint32_t clientSince = 0;
static String tcpLine;
static String netSsid[MAX_NETS], netPass[MAX_NETS];
static int netCount = 0;
static String token;
static bool scanning = false, mdnsUp = false;
static uint32_t nextTry = 0;
static String lastWifiState;

static Print *out = &LINK;                       // where replies go: whoever sent the line being handled
static Stream *in = &LINK;                       // and where that line came from (fput reads its bytes from it)
static bool fromUsb = true;

static int moodClip = -1, eventClip = -1;         // what he's doing, and a clip playing over it (or -1)
static uint32_t moodStart = 0, eventStart = 0, lastHeard = 0;
static int brightness = -1;
static bool forceRedraw = false;
static String line;

// ---- backlight (Arduino-ESP32 core 3.x and 2.x name the PWM calls differently) ----
static void setBacklight(int percent) {
  percent = constrain(percent, 0, 100);
  if (percent == brightness) return;
  brightness = percent;
  uint32_t duty = (uint32_t)percent * 255 / 100;
#if ESP_ARDUINO_VERSION_MAJOR >= 3
  ledcWrite(PIN_LCD_BL, duty);
#else
  ledcWrite(0, duty);
#endif
}
static void backlightBegin() {
#if ESP_ARDUINO_VERSION_MAJOR >= 3
  ledcAttach(PIN_LCD_BL, 5000, 8);
#else
  ledcSetup(0, 5000, 8);
  ledcAttachPin(PIN_LCD_BL, 0);
#endif
}

// ---- his animations ----
static bool loadFrames() {
  free(clips); free(frames);                         // (again, after new animations arrive)
  clips = nullptr; frames = nullptr; store = nullptr; clipCount = 0; frameCount = 0; moodClip = eventClip = -1;
  esp_partition_iterator_t it = esp_partition_find(ESP_PARTITION_TYPE_DATA, ESP_PARTITION_SUBTYPE_ANY, NULL);
  while (it) {                                       // whichever data partition holds frames.bin
    const esp_partition_t *p = esp_partition_get(it);
    uint8_t head[16];
    if (esp_partition_read(p, 0, head, sizeof head) == ESP_OK && !memcmp(head, "FOXF", 4) && head[4] == 1) {
      store = p; esp_partition_iterator_release(it); break;
    }
    it = esp_partition_next(it);
  }
  if (!store) return false;
  uint8_t head[16];
  esp_partition_read(store, 0, head, sizeof head);
  memcpy(&fps, head + 6, 2); memcpy(&clipCount, head + 10, 2); memcpy(&frameCount, head + 12, 4);
  if (!fps || !clipCount || !frameCount || clipCount > 500 || frameCount > 20000) { store = nullptr; return false; }
  clips = (Clip *)malloc(clipCount * sizeof(Clip));
  frames = (FrameRef *)malloc(frameCount * sizeof(FrameRef));
  if (!clips || !frames) { store = nullptr; return false; }
  esp_partition_read(store, 16, clips, clipCount * sizeof(Clip));
  esp_partition_read(store, 16 + clipCount * sizeof(Clip), frames, frameCount * sizeof(FrameRef));
  for (int i = 0; i < clipCount; i++) clips[i].name[23] = 0;
  return true;
}

static int findClip(String name, int kind) {        // "tap_disco_working" -> tap_disco, "wake_night" -> wake
  while (name.length()) {
    for (int i = 0; i < clipCount; i++) if (clips[i].kind == kind && name == clips[i].name) return i;
    int u = name.lastIndexOf('_');
    if (u <= 0) break;
    name = name.substring(0, u);
  }
  return -1;
}
static int moodFor(const String &mood) {
  int i = findClip(mood, 0);
  if (i >= 0) return i;
  const char *alias[][2] = {{"waiting", "alert"}, {"longhaul", "working"}, {"meeting", "alert"}, {"printfail", "alert"},
                            {"printdone", "done"}, {"boombox", "done"}, {"hop", "awake"}};   // older frames.bin
  for (auto &a : alias) if (mood == a[0]) return findClip(a[1], 0);
  return findClip("idle", 0);
}
static void setMood(const String &mood) {
  int i = moodFor(mood);
  if (i != moodClip) { moodClip = i; moodStart = millis(); }
}
static bool isNight() { return moodClip >= 0 && !strcmp(clips[moodClip].name, "night"); }

// ---- drawing ----
static int onBlock(JPEGDRAW *d) {                   // JPEGDEC hands over the picture a block at a time
  for (int y = 0; y < d->iHeight; y++) {
    int ty = d->y + y;
    if (ty >= FRAME_SIZE) break;
    int w = min(d->iWidth, FRAME_SIZE - d->x);
    uint16_t *src = d->pPixels + y * d->iWidth, *row = frameBuf + ty * FRAME_SIZE;
    if (mirrorX) for (int x = 0; x < w; x++) row[FRAME_SIZE - 1 - (d->x + x)] = src[x];
    else memcpy(row + d->x, src, w * 2);
  }
  return 1;
}
static void applyOrientation(int r, bool m, bool save) {
  rotation = constrain(r, 0, 3); mirrorX = m;
  gfx->setRotation(rotation);
  gfx->fillScreen(0x0000);
  if (save) { prefs.putInt("rot", rotation); prefs.putBool("mirror", mirrorX); }
}

static bool sleepingCorner();
static bool showingSong();
static void drawSong();
static bool unhex(const String &h, String &outStr);
static void drawCorner();
static void drawFrame(uint32_t f) {
  if (f >= frameCount) return;
  const FrameRef &r = frames[f];
  if (r.length > sizeof jpgBuf || esp_partition_read(store, r.offset, jpgBuf, r.length) != ESP_OK) return;
  if (jpeg.openRAM(jpgBuf, r.length, onBlock)) {
    jpeg.setPixelType(RGB565_LITTLE_ENDIAN);
    if (sleepingCorner()) {                          // asleep: half size, low down, the clock and weather above
      memset(frameBuf, 0, FRAME_SIZE * FRAME_SIZE * 2);
      jpeg.decode(60, 116, JPEG_SCALE_HALF);
      drawCorner();
    } else {
      jpeg.decode(0, 0, 0);
      if (showingSong()) drawSong();
    }
    jpeg.close();
    gfx->draw16bitRGBBitmap(nudgeX, nudgeY, frameBuf, FRAME_SIZE, FRAME_SIZE);
  }
}

// ---- his sleeping corner: the clock and the weather ----
static bool clockOn = false, clock24 = false, wxOn = false;
static int64_t clockBase = 0;                        // local time (seconds since 1970) at clockAt
static uint32_t clockAt = 0, wxAt = 0;
static int wxTemp = 0, wxHi = 0, wxLo = 0;
static char wxIcon = 'e';
#define CREAM 0xFF38                                 // his line colour, warm white
#define DIM   0xBD11
#define SUNNY 0xFE8F

static bool wxFresh() { return wxOn && millis() - wxAt < 3UL * 3600 * 1000; }
static bool sleepingCorner() {
  if (eventClip >= 0 || moodClip < 0 || !(clockOn || wxFresh())) return false;
  return !strcmp(clips[moodClip].name, "idle") || !strcmp(clips[moodClip].name, "night");
}
static inline uint16_t blend565(uint16_t bg, uint16_t fg, uint8_t a) {     // a: 0 (bg) to 15 (fg)
  if (a >= 15) return fg;
  if (!a) return bg;
  uint32_t r = ((fg >> 11) * a + (bg >> 11) * (15 - a)) / 15;
  uint32_t g = (((fg >> 5) & 63) * a + ((bg >> 5) & 63) * (15 - a)) / 15;
  uint32_t b = ((fg & 31) * a + (bg & 31) * (15 - a)) / 15;
  return (r << 11) | (g << 5) | b;
}
static int textWidth(const FoxFont &f, const char *s) {
  int w = 0;
  for (; *s; s++) { uint8_t c = *s; if (c >= f.first && c < f.first + f.count) w += f.glyphs[c - f.first].advance; }
  return w;
}
// Into the frame (so it's mirrored with him when the prism needs it); returns where the next letter goes.
static int drawText(const FoxFont &f, const char *s, int x, int baseline, uint16_t colour) {
  for (; *s; s++) {
    uint8_t c = *s;
    if (c < f.first || c >= f.first + f.count) continue;
    const FoxGlyph &g = f.glyphs[c - f.first];
    for (int yy = 0; yy < g.h; yy++) {
      int py = baseline - g.top + yy;
      if (py < 0 || py >= FRAME_SIZE) continue;
      for (int xx = 0; xx < g.w; xx++) {
        int px = x + g.left + xx;
        if (px < 0 || px >= FRAME_SIZE) continue;
        uint32_t i = (uint32_t)yy * g.w + xx;
        uint8_t v = f.bits[g.offset + i / 2], a = (i & 1) ? (v & 15) : (v >> 4);
        if (!a) continue;
        uint16_t &p = frameBuf[py * FRAME_SIZE + (mirrorX ? FRAME_SIZE - 1 - px : px)];
        p = blend565(p, colour, a);
      }
    }
    x += g.advance;
  }
  return x;
}
static void civil(int64_t z, int &y, unsigned &m, unsigned &d) {   // days since 1970 -> date (Howard Hinnant's)
  z += 719468;
  int64_t era = (z >= 0 ? z : z - 146096) / 146097;
  unsigned doe = (unsigned)(z - era * 146097), yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
  unsigned doy = doe - (365 * yoe + yoe / 4 - yoe / 100), mp = (5 * doy + 2) / 153;
  d = doy - (153 * mp + 2) / 5 + 1; m = mp < 10 ? mp + 3 : mp - 9; y = (int)(yoe + era * 400) + (m <= 2);
}
static void drawCorner() {
  char buf[40];
  if (clockOn) {
    int64_t now = clockBase + (millis() - clockAt) / 1000;
    int secs = (int)(((now % 86400) + 86400) % 86400), h = secs / 3600, m = secs / 60 % 60;
    if (clock24) snprintf(buf, sizeof buf, "%d:%02d", h, m);
    else snprintf(buf, sizeof buf, "%d:%02d", h % 12 ? h % 12 : 12, m);
    drawText(FONT_CLOCK, buf, 120 - textWidth(FONT_CLOCK, buf) / 2, 70, CREAM);
    if (!wxFresh()) {                               // no weather: the date instead
      static const char *DAY[] = {"Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"};
      static const char *MON[] = {"Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"};
      int64_t days = now >= 0 ? now / 86400 : (now - 86399) / 86400;
      int y; unsigned mo, d; civil(days, y, mo, d);
      snprintf(buf, sizeof buf, "%s, %s %u", DAY[(int)(((days + 4) % 7 + 7) % 7)], MON[mo - 1], d);
      drawText(FONT_SMALL, buf, 120 - textWidth(FONT_SMALL, buf) / 2, 102, DIM);
    }
  }
  if (wxFresh()) {
    char icon[2] = {wxIcon, 0}, temp[12], range[24];
    snprintf(temp, sizeof temp, "%d\x7f", wxTemp);
    snprintf(range, sizeof range, "  %d\x7f / %d\x7f", wxHi, wxLo);
    int w = textWidth(FONT_ICONS, icon) + 6 + textWidth(FONT_SMALL, temp) + textWidth(FONT_SMALL, range);
    int x = 120 - w / 2, base = clockOn ? 102 : 64;
    x = drawText(FONT_ICONS, icon, x, base + 2, wxIcon == 'a' || wxIcon == 'c' ? SUNNY : CREAM) + 6;
    x = drawText(FONT_SMALL, temp, x, base, CREAM);
    drawText(FONT_SMALL, range, x, base, DIM);
  }
}
// ---- the song under his boombox ----
static char song[96] = "";
static void songCommand(const String &arg) {          // m <hex> / m off
  song[0] = 0;
  if (arg != "off") {
    String t;
    if (unhex(arg, t)) { t.trim(); strncpy(song, t.c_str(), sizeof song - 1); song[sizeof song - 1] = 0; }
  }
  for (char *c = song; *c; c++) if (*c < 32 || *c > 126) *c = ' ';
  forceRedraw = true;
}
static bool showingSong() {
  return song[0] && eventClip < 0 && moodClip >= 0 && !strcmp(clips[moodClip].name, "boombox");
}
static void drawSong() {                              // centred if it fits, otherwise scrolling right to left
  const int base = 231, room = FRAME_SIZE - 16, w = textWidth(FONT_SMALL, song);
  if (w <= room) { drawText(FONT_SMALL, song, (FRAME_SIZE - w) / 2, base, CREAM); return; }
  const int gap = 48, loop = w + gap;
  int shift = (int)((millis() / 25) % loop);           // 40 pixels a second
  drawText(FONT_SMALL, song, 8 - shift, base, CREAM);
  drawText(FONT_SMALL, song, 8 - shift + loop, base, CREAM);
}

static void timeCommand(const String &arg) {         // t <unix> <offset> <24h> / t off
  if (arg == "off") { clockOn = false; forceRedraw = true; return; }
  int a = arg.indexOf(' '), b = arg.indexOf(' ', a + 1);
  if (a < 0) return;
  int64_t unix = strtoll(arg.c_str(), nullptr, 10);
  long offset = strtol(arg.c_str() + a + 1, nullptr, 10);
  if (unix < 1700000000LL) return;
  clockBase = unix + offset; clockAt = millis(); clockOn = true;
  clock24 = b > 0 && arg.substring(b + 1).toInt() == 1;
  forceRedraw = true;
}
static void weatherCommand(const String &arg) {      // w <temp> <icon> <hi> <lo> / w off
  if (arg == "off") { wxOn = false; forceRedraw = true; return; }
  char icon[12] = {0}; int t, hi, lo;
  if (sscanf(arg.c_str(), "%d %11s %d %d", &t, icon, &hi, &lo) != 4) return;
  static const char *NAMES[] = {"sun", "moon", "partsun", "partmoon", "cloud", "fog", "rain", "snow", "storm"};
  wxIcon = 'e';
  for (int i = 0; i < 9; i++) if (!strcmp(icon, NAMES[i])) wxIcon = 'a' + i;
  wxTemp = t; wxHi = hi; wxLo = lo; wxAt = millis(); wxOn = true;
  forceRedraw = true;
}

static void noFrames() {                            // the program's on, but frames.bin isn't yet
  gfx->fillScreen(0x0000);
  gfx->setTextColor(0xFBE8); gfx->setTextSize(2);
  gfx->setCursor(24, 84);  gfx->println("No animations yet");
  gfx->setTextColor(0xFFFF); gfx->setTextSize(1);
  gfx->setCursor(24, 120); gfx->println("On the Mac, from fox-buddy:");
  gfx->setCursor(24, 138); gfx->println("bash cube/flash.sh frames");
}

// ---- the Mac ----
static String hexOf(const String &s) {
  static const char *d = "0123456789abcdef";
  String h; for (size_t i = 0; i < s.length(); i++) { uint8_t c = s[i]; h += d[c >> 4]; h += d[c & 15]; }
  return h;
}
static bool unhex(const String &h, String &outStr) {
  if (h.length() % 2 || h.length() > 200) return false;
  outStr = "";
  for (size_t i = 0; i < h.length(); i += 2) {
    char b[3] = {h[i], h[i + 1], 0}; char *end;
    long v = strtol(b, &end, 16);
    if (*end) return false;
    outStr += (char)v;
  }
  return true;
}
static String wifiState() {
  if (!netCount) return "wifi off 0";
  if (WiFi.status() == WL_CONNECTED)
    return "wifi on " + String(netCount) + " " + WiFi.localIP().toString() + " " + hexOf(WiFi.SSID());
  return "wifi searching " + String(netCount);
}
static void tellBoth(const String &ln) {         // news for whoever's listening, on USB and the network
  LINK.println(ln);
  if (client && client.connected() && clientAuthed) client.println(ln);
}

static void hello() {
  out->printf("fox cube ready %d %d %d %d %d\n", rotation, mirrorX ? 1 : 0, nudgeX, nudgeY, dayLevel);
  out->printf("frames %u\n", store ? frameCount : 0);
  out->println(wifiState());
}

static void loadNets() {
  netCount = constrain(prefs.getInt("nets", 0), 0, MAX_NETS);
  for (int i = 0; i < netCount; i++) {
    netSsid[i] = prefs.getString(("ssid" + String(i)).c_str(), "");
    netPass[i] = prefs.getString(("pass" + String(i)).c_str(), "");
  }
  token = prefs.getString("token", "");
  if (token.length() != 32) {                        // first start: make the pairing token
    token = "";
    for (int i = 0; i < 4; i++) { char b[9]; snprintf(b, sizeof b, "%08lx", (unsigned long)esp_random()); token += b; }
    prefs.putString("token", token);
  }
}
static void saveNets() {
  prefs.putInt("nets", netCount);
  for (int i = 0; i < MAX_NETS; i++) {
    String k = String(i);
    if (i < netCount) { prefs.putString(("ssid" + k).c_str(), netSsid[i]); prefs.putString(("pass" + k).c_str(), netPass[i]); }
    else { prefs.remove(("ssid" + k).c_str()); prefs.remove(("pass" + k).c_str()); }
  }
  WiFi.disconnect(); scanning = false; nextTry = 0;  // try again with the new list
}
static void wifiCommand(const String &arg) {
  int sp = arg.indexOf(' ');
  String sub = sp > 0 ? arg.substring(0, sp) : arg, rest = sp > 0 ? arg.substring(sp + 1) : "";
  rest.trim();
  if (sub == "add") {
    int sp2 = rest.indexOf(' ');
    String ssid, pass;
    if (!unhex(sp2 > 0 ? rest.substring(0, sp2) : rest, ssid) || !unhex(sp2 > 0 ? rest.substring(sp2 + 1) : "", pass) || !ssid.length() || ssid.length() > 32 || pass.length() > 63) {
      out->println("err wifi add <ssid hex> <password hex>"); return;
    }
    int at = -1;
    for (int i = 0; i < netCount; i++) if (netSsid[i] == ssid) at = i;
    if (at < 0) {
      if (netCount == MAX_NETS) { for (int i = 1; i < MAX_NETS; i++) { netSsid[i - 1] = netSsid[i]; netPass[i - 1] = netPass[i]; } netCount--; }
      at = netCount++;
    }
    netSsid[at] = ssid; netPass[at] = pass;
    saveNets();
    out->printf("wifi saved %d\n", netCount);
  } else if (sub == "forget") {
    String ssid;
    if (!unhex(rest, ssid)) { out->println("err wifi forget <ssid hex>"); return; }
    int w = 0;
    for (int i = 0; i < netCount; i++) if (netSsid[i] != ssid) { netSsid[w] = netSsid[i]; netPass[w] = netPass[i]; w++; }
    netCount = w; saveNets();
    out->printf("wifi saved %d\n", netCount);
  } else if (sub == "clear") {
    netCount = 0; saveNets();
    out->println("wifi saved 0");
  } else {
    out->println("err wifi add|forget|clear");
  }
}

// Network names compared the forgiving way: any case, and curly apostrophes ("Justin’s iPhone", as
// iPhones name their hotspot) the same as straight ones.
static String plainName(const String &s) {
  String t = s;
  t.replace("\xE2\x80\x99", "'"); t.replace("\xE2\x80\x98", "'");
  t.trim(); t.toLowerCase();
  return t;
}

// Joins the strongest saved network it can see. The scan runs in the background so he keeps moving.
// After each look it says what it saw ("wifi seen <names in hex>", strongest first) and which one it's
// trying ("wifi tried <name>"), so the Mac can say why it isn't joining.
static void wifiStep(uint32_t now) {
  if (!netCount) {
    if (WiFi.getMode() != WIFI_OFF && WiFi.status() != WL_CONNECTED) WiFi.mode(WIFI_OFF);
  } else if (WiFi.status() == WL_CONNECTED) {
    if (!mdnsUp) {
      mdnsUp = MDNS.begin("foxcube");
      if (mdnsUp) MDNS.addService("foxcube", "tcp", WIFI_PORT);
      static bool listening = false;
      if (!listening) { server.begin(); server.setNoDelay(true); listening = true; }
    }
  } else {
    if (mdnsUp) { MDNS.end(); mdnsUp = false; }
    if (scanning) {
      int n = WiFi.scanComplete();
      if (n >= 0) {
        int best = -1, bestRssi = -1000;
        String bestName, seen;
        for (int k = 0; k < n; k++)
          for (int i = 0; i < netCount; i++)
            if (plainName(WiFi.SSID(k)) == plainName(netSsid[i]) && WiFi.RSSI(k) > bestRssi) { best = i; bestRssi = WiFi.RSSI(k); bestName = WiFi.SSID(k); }
        for (int k = 0, shown = 0; k < n && shown < 10; k++) {       // (the scan comes back strongest first)
          String name = WiFi.SSID(k);
          if (!name.length() || (seen + " ").indexOf(" " + hexOf(name) + " ") >= 0) continue;
          seen += " " + hexOf(name); shown++;
        }
        WiFi.scanDelete(); scanning = false;
        tellBoth("wifi seen" + seen);
        if (best >= 0) { WiFi.begin(bestName.c_str(), netPass[best].c_str()); tellBoth("wifi tried " + hexOf(bestName)); }
        nextTry = now + 15000;                       // give it time to join before looking again
      } else if (n == WIFI_SCAN_FAILED) { scanning = false; nextTry = now + 5000; }
    } else if (now >= nextTry) {
      WiFi.mode(WIFI_STA); WiFi.setHostname("foxcube"); WiFi.setSleep(false); WiFi.setAutoReconnect(true);
      WiFi.disconnect();
      WiFi.scanNetworks(true); scanning = true;
    }
  }
  String st = wifiState();
  if (st != lastWifiState) { lastWifiState = st; tellBoth(st); }
}

// ---- new animations over the network ----
static const esp_partition_t *upload = nullptr;
static uint32_t uploadSize = 0;

static const esp_partition_t *framesArea() {         // where frames.bin lives (or goes, the first time)
  if (store) return store;
  const esp_partition_t *p = esp_partition_find_first(ESP_PARTITION_TYPE_DATA, ESP_PARTITION_SUBTYPE_DATA_FAT, NULL);
  if (!p) p = esp_partition_find_first(ESP_PARTITION_TYPE_DATA, ESP_PARTITION_SUBTYPE_DATA_SPIFFS, NULL);
  return p;
}
static void uploadScreen(uint32_t done) {
  uint64_t p = uploadSize ? (uint64_t)done * 100 / uploadSize : 0;
  int pct = p > 100 ? 100 : (int)p;
  gfx->fillRect(0, 96, 240, 56, 0x0000);
  gfx->setTextColor(0xFBE8); gfx->setTextSize(2);
  gfx->setCursor(24, 100); gfx->print("New animations");
  gfx->setTextColor(0xFFFF); gfx->setCursor(24, 126); gfx->printf("%d%%", pct);
}
static void framesCommand(const String &word, const String &arg) {
  int sp = arg.indexOf(' ');
  uint32_t a = strtoul(arg.c_str(), nullptr, 10), b = sp > 0 ? strtoul(arg.c_str() + sp + 1, nullptr, 10) : 0;
  if (word == "fbegin") {
    const esp_partition_t *p = framesArea();
    if (!p || !a || a > p->size) { out->println("ferr no room"); return; }
    store = nullptr;                                 // stop him
    free(clips); free(frames); clips = nullptr; frames = nullptr; clipCount = 0; frameCount = 0; moodClip = eventClip = -1;
    upload = p; uploadSize = a;
    esp_partition_erase_range(p, 0, 4096);
    gfx->fillScreen(0x0000); uploadScreen(0);
    out->printf("fok begin %u\n", (unsigned)p->size);
  } else if (!upload) {
    out->println("ferr fbegin first");
  } else if (word == "fsum") {
    if (a + b > upload->size) { out->println("ferr range"); return; }
    MD5Builder md5; md5.begin();
    for (uint32_t at = 0; at < b; at += 4096) {
      uint32_t n = b - at > 4096 ? 4096 : b - at;
      if (esp_partition_read(upload, a + at, jpgBuf, n) != ESP_OK) { out->println("ferr read"); return; }
      md5.add(jpgBuf, (uint16_t)n);
    }
    md5.calculate();
    out->printf("fsum %u %s\n", (unsigned)a, md5.toString().c_str());
  } else if (word == "fput") {
    if (a % 4096 || !b || b > 32768 || a + b > upload->size) { out->println("ferr range"); return; }
    in->setTimeout(10000);
    if (in->readBytes(jpgBuf, b) != b) { out->println("ferr short"); return; }
    uint32_t span = (b + 4095) & ~4095u;
    if (esp_partition_erase_range(upload, a, span) != ESP_OK || esp_partition_write(upload, a, jpgBuf, b) != ESP_OK) {
      out->println("ferr write"); return;
    }
    uploadScreen(a + b);
    out->printf("fok %u\n", (unsigned)a);
  } else if (word == "fend") {
    upload = nullptr;
    if (loadFrames()) { gfx->fillScreen(0x0000); setMood("awake"); forceRedraw = true; } else noFrames();
    out->printf("frames %u\n", store ? frameCount : 0);
  }
}

static void handle(String cmd) {
  cmd.trim();
  if (!cmd.length()) return;
  lastHeard = millis();
  if (cmd == "token") { if (fromUsb) out->println("token " + token); else out->println("err usb only"); return; }
  if (cmd.startsWith("wifi ")) { if (fromUsb) wifiCommand(cmd.substring(5)); else out->println("err usb only"); return; }
  if (cmd == "?") { hello(); return; }
  int space = cmd.indexOf(' ');
  String word = space > 0 ? cmd.substring(0, space) : cmd;
  if (word == "fbegin" || word == "fsum" || word == "fput" || word == "fend") { framesCommand(word, space > 0 ? cmd.substring(space + 1) : ""); return; }
  String arg = space > 0 ? cmd.substring(space + 1) : "";
  arg.trim();
  char k = word.length() == 1 ? word[0] : 0;
  if (k == 's' && store) setMood(arg);
  else if (k == 'e' && store) {
    int i = findClip(arg, 1);
    if (i >= 0) { eventClip = i; eventStart = millis(); }
  }
  else if (k == 't') timeCommand(arg);
  else if (k == 'w') weatherCommand(arg);
  else if (k == 'm') songCommand(arg);
  else if (word == "orient") {
    int sp = arg.indexOf(' ');
    applyOrientation(arg.toInt(), sp > 0 && arg.substring(sp + 1).toInt() == 1, true);
    forceRedraw = true;
    out->printf("orientation %d %d\n", rotation, mirrorX ? 1 : 0);
  } else if (word == "nudge") {
    int sp = arg.indexOf(' ');
    nudgeX = constrain(arg.toInt(), -60, 60);
    nudgeY = sp > 0 ? constrain(arg.substring(sp + 1).toInt(), -60, 60) : 0;
    prefs.putInt("nx", nudgeX); prefs.putInt("ny", nudgeY);
    gfx->fillScreen(0x0000); forceRedraw = true;
    out->printf("nudge %d %d\n", nudgeX, nudgeY);
  }
  else if (k == 'b') {
    dayLevel = constrain(arg.toInt(), 10, 100); prefs.putInt("bri", dayLevel);
    out->printf("brightness %d\n", dayLevel);
  }
  // 'h' (heartbeat) only needs to count as hearing from the Mac; anything else is ignored for now
}

void setup() {
  LINK.begin(115200);
  backlightBegin();
  setBacklight(0);
  gfx->begin(80000000);
  prefs.begin("foxcube", false);
  applyOrientation(prefs.getInt("rot", 0), prefs.getBool("mirror", false), false);
  nudgeX = prefs.getInt("nx", 0); nudgeY = prefs.getInt("ny", 0);
  dayLevel = prefs.getInt("bri", BRIGHT_DAY);
  loadNets();
  frameBuf = (uint16_t *)heap_caps_malloc(FRAME_SIZE * FRAME_SIZE * 2, MALLOC_CAP_8BIT);
  setBacklight(dayLevel);
  if (loadFrames()) setMood("awake");               // he wakes up when he's plugged in
  else noFrames();
  hello();
}

void loop() {
  while (LINK.available()) {
    char c = LINK.read();
    if (c == '\n') { out = &LINK; in = &LINK; fromUsb = true; handle(line); line = ""; }
    else if (line.length() < 300) line += c;
  }
  uint32_t now = millis();
  wifiStep(now);
  if (WiFi.status() == WL_CONNECTED && server.hasClient()) {               // a new connection replaces the old one (the Mac reconnecting)
    if (client) client.stop();
#if ESP_ARDUINO_VERSION_MAJOR >= 3
    client = server.accept();
#else
    client = server.available();
#endif
    clientAuthed = false; clientSince = now; tcpLine = "";
  }
  if (client) {
    if (!client.connected() || (!clientAuthed && now - clientSince > 5000)) { client.stop(); clientAuthed = false; }
    while (client && client.available()) {
      char c = client.read();
      if (c != '\n') { if (tcpLine.length() < 300) tcpLine += c; continue; }
      String ln = tcpLine; tcpLine = ""; ln.trim();
      if (!clientAuthed) {
        if (token.length() == 32 && ln == "auth " + token) { clientAuthed = true; out = &client; in = &client; fromUsb = false; hello(); }
        else { client.stop(); break; }
      } else { out = &client; in = &client; fromUsb = false; handle(ln); }
    }
    out = &LINK; in = &LINK; fromUsb = true;
  }
  bool offline = lastHeard == 0 ? now > OFFLINE_AFTER_MS : now - lastHeard > OFFLINE_AFTER_MS;
  setBacklight(offline ? dayLevel * BRIGHT_OFFLINE / 100 : isNight() ? dayLevel * BRIGHT_NIGHT / 100 : dayLevel);
  if (!store || !frameBuf) { delay(20); return; }
  if (offline && moodClip >= 0 && strcmp(clips[moodClip].name, "idle")) setMood("idle");

  // which frame belongs to this moment: by the clock, so a slow frame skips ahead instead of slowing him down.
  // A clip plays once over his mood, then he's back to the mood where it would have been.
  static uint32_t shown = UINT32_MAX;
  uint32_t f;
  #define CLIP_FPS(i) (clips[i].fps ? clips[i].fps : fps)
  if (eventClip >= 0 && (uint64_t)(now - eventStart) * CLIP_FPS(eventClip) / 1000 >= clips[eventClip].count) eventClip = -1;
  if (eventClip >= 0) f = clips[eventClip].first + (uint64_t)(now - eventStart) * CLIP_FPS(eventClip) / 1000;
  else if (moodClip >= 0) f = clips[moodClip].first + ((uint64_t)(now - moodStart) * CLIP_FPS(moodClip) / 1000) % clips[moodClip].count;
  else return;
  static uint32_t lastMinute = 0;
  if (sleepingCorner() && now - lastMinute >= 1000) { lastMinute = now; forceRedraw = true; }   // the clock moves on
  static uint32_t lastScroll = 0;
  if (showingSong() && now - lastScroll >= 50) { lastScroll = now; forceRedraw = true; }         // the song scrolls smoothly
  if ((f != shown || forceRedraw)) { drawFrame(f); shown = f; forceRedraw = false; }
  delay(1);
}
