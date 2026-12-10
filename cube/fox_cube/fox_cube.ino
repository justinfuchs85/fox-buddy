// Fox Cube: Narmeset on a Waveshare ESP32-S3-LCD-1.3 (240 x 240 ST7789, often in a prism cube).
//
// Plug it into the Mac with USB. cube/cube_link.py on the Mac reads his mood from Fox Buddy's bridge and
// sends it here, one line at a time:
//   s <mood>     show a mood (idle, working, alert, done, night, awake, letter, flag, and the bridge's others)
//   h <seconds>  heartbeat (seconds since local midnight); with none for a minute he goes back to idle, dimmed
//   b <10-100>   daytime brightness (night and offline are a share of it), remembered
//   orient <r> <m>  rotation 0-3 and mirror 0/1 (left-right), remembered across restarts
//   nudge <dx> <dy> move him by that many pixels (right and down are positive), remembered too
//   (Whole words, because Fox Buddy's helper speaks the old Lump protocol, where "o" and "n" mean other things.)
//   ?            answers "fox cube ready <rotation> <mirror> <nudge x> <nudge y> <brightness>" (so the Mac
//                knows it found the cube, not some other USB gadget, and how it's set up)
//
// Arduino IDE settings (Tools menu): board "ESP32S3 Dev Module", USB CDC On Boot: Disabled (the USB-C port
// is a CH343 USB-serial chip on UART0, not the ESP32's own USB),
// Flash Size: 16MB (128Mb), Partition Scheme: 16M Flash (3MB APP/9.9MB FATFS), PSRAM: OPI PSRAM (not required). Libraries: "GFX Library for Arduino" (Arduino_GFX) and "JPEGDEC".
// Build with Sketch > Export Compiled Binary, then put it on the board with cube/flash.sh (see cube/README.md).

#include <Arduino_GFX_Library.h>
#include <JPEGDEC.h>
#include <esp_heap_caps.h>
#include <Preferences.h>
#include "frames.h"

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
static uint16_t *frameBuf = nullptr;              // a whole frame, pushed to the screen in one go (no tearing)
static uint8_t jpgBuf[48 * 1024];                 // one frame's JPEG, decoded from base64

static int clipIndex = 0, wantClip = 0;
static uint32_t clipStart = 0, lastHeard = 0;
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

// ---- moods ----
static int clipFor(const String &mood) {
  for (int i = 0; i < CLIP_COUNT; i++) if (mood == CLIPS[i].mood) return i;
  // the bridge's moods that have no loop of their own here, mapped to the closest one
  const char *alias[][2] = {
    {"waiting", "alert"}, {"longhaul", "working"}, {"meeting", "alert"}, {"boombox", "done"},
    {"hop", "awake"}, {"printdone", "done"}, {"printfail", "alert"},
  };
  for (auto &a : alias) if (mood == a[0]) return clipFor(a[1]);
  return 0;                                         // idle
}
static bool isNight() { return strcmp(CLIPS[clipIndex].mood, "night") == 0; }

// ---- drawing ----
static int base64Decode(const char *in, uint32_t len, uint8_t *out, uint32_t cap) {
  static int8_t table[256];
  static bool ready = false;
  if (!ready) {
    memset(table, -1, sizeof table);
    const char *abc = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    for (int i = 0; i < 64; i++) table[(uint8_t)abc[i]] = i;
    ready = true;
  }
  uint32_t n = 0, acc = 0; int bits = 0;
  for (uint32_t i = 0; i < len; i++) {
    int8_t v = table[(uint8_t)in[i]];
    if (v < 0) continue;                              // '=' padding
    acc = (acc << 6) | v; bits += 6;
    if (bits >= 8) { bits -= 8; if (n >= cap) return -1; out[n++] = (acc >> bits) & 0xFF; }
  }
  return n;
}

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

static void drawFrame(int f) {
  const FrameRef &r = FRAMES[f];
  int n = base64Decode(FRAMES_B64 + r.offset, r.length, jpgBuf, sizeof jpgBuf);
  if (n <= 0) return;
  if (jpeg.openRAM(jpgBuf, n, onBlock)) {
    jpeg.setPixelType(RGB565_LITTLE_ENDIAN);
    jpeg.decode(0, 0, 0);
    jpeg.close();
    gfx->draw16bitRGBBitmap(nudgeX, nudgeY, frameBuf, FRAME_SIZE, FRAME_SIZE);
  }
}

// ---- the Mac ----
static void hello() {
  LINK.printf("fox cube ready %d %d %d %d %d\n", rotation, mirrorX ? 1 : 0, nudgeX, nudgeY, dayLevel);
}

static void handle(String cmd) {
  cmd.trim();
  if (!cmd.length()) return;
  lastHeard = millis();
  if (cmd == "?") { hello(); return; }
  int space = cmd.indexOf(' ');
  String word = space > 0 ? cmd.substring(0, space) : cmd;
  String arg = space > 0 ? cmd.substring(space + 1) : "";
  arg.trim();
  char k = word.length() == 1 ? word[0] : 0;
  if (k == 's') wantClip = clipFor(arg);
  else if (word == "orient") {
    int sp = arg.indexOf(' ');
    applyOrientation(arg.toInt(), sp > 0 && arg.substring(sp + 1).toInt() == 1, true);
    clipStart = millis(); forceRedraw = true;
    LINK.printf("orientation %d %d\n", rotation, mirrorX ? 1 : 0);
  } else if (word == "nudge") {
    int sp = arg.indexOf(' ');
    nudgeX = constrain(arg.toInt(), -60, 60);
    nudgeY = sp > 0 ? constrain(arg.substring(sp + 1).toInt(), -60, 60) : 0;
    prefs.putInt("nx", nudgeX); prefs.putInt("ny", nudgeY);
    gfx->fillScreen(0x0000); forceRedraw = true;
    LINK.printf("nudge %d %d\n", nudgeX, nudgeY);
  }
  else if (k == 'b') {
    dayLevel = constrain(arg.toInt(), 10, 100); prefs.putInt("bri", dayLevel);
    LINK.printf("brightness %d\n", dayLevel);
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
  frameBuf = (uint16_t *)heap_caps_malloc(FRAME_SIZE * FRAME_SIZE * 2, MALLOC_CAP_8BIT);
  setBacklight(dayLevel);
  clipIndex = wantClip = clipFor("awake");          // he wakes up when he's plugged in
  clipStart = millis();
  hello();
}

void loop() {
  while (LINK.available()) {
    char c = LINK.read();
    if (c == '\n') { handle(line); line = ""; }
    else if (line.length() < 200) line += c;
  }
  uint32_t now = millis();
  bool offline = lastHeard == 0 ? now > OFFLINE_AFTER_MS : now - lastHeard > OFFLINE_AFTER_MS;
  if (offline) wantClip = clipFor("idle");
  if (wantClip != clipIndex) { clipIndex = wantClip; clipStart = now; }
  setBacklight(offline ? dayLevel * BRIGHT_OFFLINE / 100 : isNight() ? dayLevel * BRIGHT_NIGHT / 100 : dayLevel);

  // which frame belongs to this moment: by the clock, so a slow frame skips ahead instead of slowing him down
  static int shown = -1;
  const Clip &clip = CLIPS[clipIndex];
  int f = clip.first + ((now - clipStart) * FRAME_FPS / 1000) % clip.count;
  if ((f != shown || forceRedraw) && frameBuf) { drawFrame(f); shown = f; forceRedraw = false; }
  delay(1);
}
