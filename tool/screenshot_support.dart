import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

class Profile {
  const Profile(
    this.width,
    this.height,
    this.scale,
    this.label, {
    this.statusBar = true,
    this.existingInset = false,
  });
  final int width, height;
  final double scale;
  final String label;
  final bool statusBar, existingInset;
  int get appHeight => height - (statusBar && !existingInset ? 24 : 0);
  int get pixelWidth => (width * scale).round();
  int get pixelHeight => (height * scale).round();
}

const profiles = {
  "phoneScreenshots": Profile(
    450,
    800,
    2.4,
    "Phone",
    statusBar: true,
    existingInset: false,
  ),
  "sevenInchScreenshots": Profile(
    1440,
    810,
    1.3333333333333333,
    "7-inch tablet",
    statusBar: true,
    existingInset: false,
  ),
  "tenInchScreenshots": Profile(
    1280,
    800,
    2,
    "10-inch tablet",
    statusBar: true,
    existingInset: false,
  ),
  "desktop": Profile(1600, 881, 1, "Desktop", statusBar: false),
};
const List<String> storeProfiles = [
  "phoneScreenshots",
  "sevenInchScreenshots",
  "tenInchScreenshots",
];
const List<String> storeFiles = [
  "1_en-US.png",
  "2_en-US.png",
  "3_en-US.png",
  "4_en-US.png",
  "5_en-US.png",
  "6_en-US.png",
  "7_en-US.png",
  "8_en-US.png",
];
const fullScenes = [
  'home',
  'schedules',
  'rooms',
  'settings',
  'map-editor',
  'history',
  'schedule-create',
  'notifications',
  'schedule-edit',
  'schedule-delete',
  'room-selection',
  'suction-picker',
  'map-rename',
  'map-split',
  'map-merge',
  'vacuum-rename',
  'settings-search',
  'settings-search-empty',
  'settings-carpet-picker',
  'logout-confirmation',
  'history-travelled',
  'history-cleaned',
  'history-runTime',
  'vacuum-picker',
  'home-cleaning',
  'home-paused',
  'home-offline',
  'map-read-only',
  'notifications-empty',
  'schedule-time-picker',
  'schedules-empty',
  'rooms-cleaning-mode',
  'rooms-selected-controls',
  'settings-empty',
  'login',
];
Set<String> expectedNames({bool full = false}) => full
    ? {for (final scene in fullScenes) 'full-$scene.png'}
    : storeFiles.toSet();
Directory captureDirectory(
  Directory root,
  String profile, {
  bool full = false,
}) => Directory(p.join(root.path, ifFull(full), profile));
String ifFull(bool full) => full ? 'full' : '';

void buildGallery(
  Directory captures,
  Directory destination,
  List<String> selectedProfiles,
) {
  destination.parent.createSync(recursive: true);
  final staged = destination.parent.createTempSync('.scrubby-gallery-');
  try {
    final sections = StringBuffer();
    for (final name in selectedProfiles) {
      final profile = profiles[name]!;
      final target = Directory(p.join(staged.path, name))..createSync();
      sections.write(
        '<section><h2>${profile.label}</h2><div class="screens $name">',
      );
      for (final scene in fullScenes) {
        final filename = 'full-$scene.png';
        final source = File(
          p.join(captureDirectory(captures, name, full: true).path, filename),
        );
        validatePng(source.readAsBytesSync(), profile);
        source.copySync(p.join(target.path, filename));
        final title = const HtmlEscape().convert(scene.replaceAll('-', ' '));
        sections.write(
          '<a href="$name/$filename"><img loading="lazy" src="$name/$filename" alt="$title"><span>$title</span></a>',
        );
      }
      sections.write('</div></section>');
    }
    File(p.join(staged.path, 'index.html')).writeAsStringSync(
      File('tool/screenshot_gallery.html').readAsStringSync().replaceFirst(
        '<!-- SCREENSHOTS -->',
        sections.toString(),
      ),
    );
    if (destination.existsSync()) destination.deleteSync(recursive: true);
    staged.renameSync(destination.path);
  } finally {
    if (staged.existsSync()) staged.deleteSync(recursive: true);
  }
}

void validatePng(List<int> bytes, Profile profile) {
  if (bytes.length < 26 ||
      bytes.length > 8 * 1024 * 1024 ||
      !const [
        137,
        80,
        78,
        71,
        13,
        10,
        26,
        10,
      ].asMap().entries.every((e) => bytes[e.key] == e.value)) {
    throw FormatException('Invalid PNG or file size');
  }
  final header = ByteData.sublistView(Uint8List.fromList(bytes.sublist(0, 26)));
  if (header.getUint32(16) != profile.pixelWidth ||
      header.getUint32(20) != profile.pixelHeight ||
      bytes[24] != 8 ||
      bytes[25] != 2) {
    throw FormatException(
      'Invalid screenshot dimensions or RGB format: ${header.getUint32(16)}x${header.getUint32(20)}',
    );
  }
}

List<int> finishScreenshot(List<int> bytes, Profile profile) {
  final app = img.decodePng(Uint8List.fromList(bytes));
  if (app == null) throw const FormatException('Invalid browser PNG');
  final offset = profile.pixelHeight - app.height;
  final barHeight = profile.existingInset
      ? (24 * profile.scale).round()
      : offset;
  if (app.width != profile.pixelWidth ||
      (offset -
                  (profile.statusBar && !profile.existingInset
                      ? 24 * profile.scale
                      : 0))
              .abs() >
          1) {
    throw StateError(
      'Wrong browser viewport: ${app.width}x${app.height}, expected ${profile.pixelWidth}x${(profile.appHeight * profile.scale).round()}',
    );
  }
  final result = img.Image(
    width: profile.pixelWidth,
    height: profile.pixelHeight,
    numChannels: 3,
  );
  img.compositeImage(result, app, dstY: offset);
  if (profile.statusBar) {
    final pixel = app.getPixel(0, profile.existingInset ? barHeight - 1 : 0);
    final bg = img.ColorRgb8(pixel.r.toInt(), pixel.g.toInt(), pixel.b.toInt());
    final fg = pixel.r * .299 + pixel.g * .587 + pixel.b * .114 > 150
        ? img.ColorRgb8(32, 33, 36)
        : img.ColorRgb8(241, 243, 244);
    // Draw at 2x logical resolution and scale to the actual device pixels.
    final bar = img.Image(width: profile.width * 2, height: 48, numChannels: 3);
    img.fill(bar, color: bg);
    img.drawString(bar, '9:41', font: img.arial24, x: 32, y: 10, color: fg);
    final right = bar.width - 32;
    img.drawString(
      bar,
      '100%',
      font: img.arial24,
      x: right - 62,
      y: 10,
      color: fg,
    );
    final battery = right - 88;
    img.fillRect(
      bar,
      x1: battery + 6,
      y1: 8,
      x2: battery + 13,
      y2: 11,
      color: fg,
    );
    img.fillRect(
      bar,
      x1: battery + 2,
      y1: 12,
      x2: battery + 17,
      y2: 36,
      color: fg,
      radius: 3,
    );
    img.fillPolygon(
      bar,
      vertices: [
        img.Point(battery - 36, 36),
        img.Point(battery - 10, 10),
        img.Point(battery - 10, 36),
      ],
      color: fg,
    );
    img.fillPolygon(
      bar,
      vertices: [
        img.Point(battery - 76, 17),
        img.Point(battery - 68, 11),
        img.Point(battery - 52, 11),
        img.Point(battery - 44, 17),
        img.Point(battery - 60, 36),
      ],
      color: fg,
    );
    img.compositeImage(
      result,
      img.copyResize(
        bar,
        width: result.width,
        height: barHeight,
        interpolation: img.Interpolation.average,
      ),
    );
  }
  final encoded = img.encodePng(result);
  validatePng(encoded, profile);
  return encoded;
}
