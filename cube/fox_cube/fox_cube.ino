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
//                "frames <count>" (0: the animations haven't been put on it yet)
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
struct Clip { char name[24]; uint8_t kind; uint8_t pad[3]; uint32_t first, count; };   // kind 1: plays once
struct FrameRef { uint32_t offset, length; };
static const esp_partition_t *store = nullptr;
static Clip *clips = nullptr;
static FrameRef *frames = nullptr;
static uint16_t clipCount = 0, fps = 12;
static uint32_t frameCount = 0;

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

static void drawFrame(uint32_t f) {
  if (f >= frameCount) return;
  const FrameRef &r = frames[f];
  if (r.length > sizeof jpgBuf || esp_partition_read(store, r.offset, jpgBuf, r.length) != ESP_OK) return;
  if (jpeg.openRAM(jpgBuf, r.length, onBlock)) {
    jpeg.setPixelType(RGB565_LITTLE_ENDIAN);
    jpeg.decode(0, 0, 0);
    jpeg.close();
    gfx->draw16bitRGBBitmap(nudgeX, nudgeY, frameBuf, FRAME_SIZE, FRAME_SIZE);
  }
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
static void hello() {
  LINK.printf("fox cube ready %d %d %d %d %d\n", rotation, mirrorX ? 1 : 0, nudgeX, nudgeY, dayLevel);
  LINK.printf("frames %u\n", store ? frameCount : 0);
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
  if (k == 's' && store) setMood(arg);
  else if (k == 'e' && store) {
    int i = findClip(arg, 1);
    if (i >= 0) { eventClip = i; eventStart = millis(); }
  }
  else if (word == "orient") {
    int sp = arg.indexOf(' ');
    applyOrientation(arg.toInt(), sp > 0 && arg.substring(sp + 1).toInt() == 1, true);
    forceRedraw = true;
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
  if (loadFrames()) setMood("awake");               // he wakes up when he's plugged in
  else noFrames();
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
  setBacklight(offline ? dayLevel * BRIGHT_OFFLINE / 100 : isNight() ? dayLevel * BRIGHT_NIGHT / 100 : dayLevel);
  if (!store || !frameBuf) { delay(20); return; }
  if (offline && moodClip >= 0 && strcmp(clips[moodClip].name, "idle")) setMood("idle");

  // which frame belongs to this moment: by the clock, so a slow frame skips ahead instead of slowing him down.
  // A clip plays once over his mood, then he's back to the mood where it would have been.
  static uint32_t shown = UINT32_MAX;
  uint32_t f;
  if (eventClip >= 0 && (uint64_t)(now - eventStart) * fps / 1000 >= clips[eventClip].count) eventClip = -1;
  if (eventClip >= 0) f = clips[eventClip].first + (uint64_t)(now - eventStart) * fps / 1000;
  else if (moodClip >= 0) f = clips[moodClip].first + ((uint64_t)(now - moodStart) * fps / 1000) % clips[moodClip].count;
  else return;
  if ((f != shown || forceRedraw)) { drawFrame(f); shown = f; forceRedraw = false; }
  delay(1);
}
