// Regenerates the launcher/brand icon assets from the PressPilot logo.
//
// The source `assets/branding/presspilot_logo.jpg` is the full lockup (P-mark
// + "PressPilot" wordmark + subtitle on a white tile). Launcher icons must be
// legible inside Android's adaptive mask, so this crops the P-mark only
// (dropping the text) and composes three assets:
//
//   assets/icon/app_icon.png            1024²  white bg, mark centred (iOS + legacy Android)
//   assets/icon/app_icon_foreground.png 1024²  transparent, mark in the adaptive safe zone
//   assets/branding/presspilot_mark.png  512²  white bg mark for the in-app BrandMark
//
// After running, run `dart run flutter_launcher_icons` and
// `dart run flutter_native_splash:create` to fan the sources out to platforms.
//
// Usage: dart run tool/generate_icons.dart
import 'dart:io';

import 'package:image/image.dart' as img;

// P-mark bounding box as fractions of the source, tuned to exclude the text.
const _left = 0.255;
const _right = 0.745;
const _top = 0.155;
const _bottom = 0.655;

void main() {
  final srcFile = File('assets/branding/presspilot_logo.jpg');
  if (!srcFile.existsSync()) {
    stderr.writeln('Missing ${srcFile.path}');
    exit(1);
  }
  final src = img.decodeJpg(srcFile.readAsBytesSync());
  if (src == null) {
    stderr.writeln('Could not decode ${srcFile.path}');
    exit(1);
  }

  final cropX = (_left * src.width).round();
  final cropY = (_top * src.height).round();
  final cropW = (_right * src.width).round() - cropX;
  final cropH = (_bottom * src.height).round() - cropY;
  final mark = img.copyCrop(
    src,
    x: cropX,
    y: cropY,
    width: cropW,
    height: cropH,
  );

  // Flood-fill the outer white tile to transparent from the borders. The
  // P-mark's interior white (the document) is enclosed by blue, so it is never
  // reached — only the surrounding background is cleared. Used for the adaptive
  // foreground so it sits seamlessly over the white adaptive background.
  img.Image cutout(img.Image input, {int threshold = 232}) {
    final out = input.convert(numChannels: 4);
    final w = out.width, h = out.height;
    final visited = List<bool>.filled(w * h, false);
    final stack = <int>[];
    bool isWhite(img.Pixel p) =>
        p.r >= threshold && p.g >= threshold && p.b >= threshold;
    void seed(int x, int y) {
      final idx = y * w + x;
      if (visited[idx]) return;
      if (isWhite(out.getPixel(x, y))) {
        visited[idx] = true;
        stack.add(idx);
      }
    }

    for (var x = 0; x < w; x++) {
      seed(x, 0);
      seed(x, h - 1);
    }
    for (var y = 0; y < h; y++) {
      seed(0, y);
      seed(w - 1, y);
    }
    while (stack.isNotEmpty) {
      final idx = stack.removeLast();
      final x = idx % w, y = idx ~/ w;
      out.setPixelRgba(x, y, 255, 255, 255, 0);
      void tryNeighbor(int nx, int ny) {
        if (nx < 0 || ny < 0 || nx >= w || ny >= h) return;
        final nidx = ny * w + nx;
        if (visited[nidx]) return;
        if (isWhite(out.getPixel(nx, ny))) {
          visited[nidx] = true;
          stack.add(nidx);
        }
      }

      tryNeighbor(x - 1, y);
      tryNeighbor(x + 1, y);
      tryNeighbor(x, y - 1);
      tryNeighbor(x, y + 1);
    }
    return out;
  }

  final markCutout = cutout(mark);

  img.Image compose({
    required img.Image source,
    required int size,
    required double coverage,
    required bool whiteBackground,
  }) {
    final canvas = img.Image(width: size, height: size, numChannels: 4);
    img.fill(
      canvas,
      color: whiteBackground
          ? img.ColorRgba8(255, 255, 255, 255)
          : img.ColorRgba8(0, 0, 0, 0),
    );
    final box = size * coverage;
    final scale = box /
        (source.width > source.height ? source.width : source.height)
            .toDouble();
    final resized = img.copyResize(
      source,
      width: (source.width * scale).round(),
      height: (source.height * scale).round(),
      interpolation: img.Interpolation.cubic,
    );
    img.compositeImage(
      canvas,
      resized,
      dstX: ((size - resized.width) / 2).round(),
      dstY: ((size - resized.height) / 2).round(),
    );
    return canvas;
  }

  void write(String path, img.Image image) {
    File(path).writeAsBytesSync(img.encodePng(image));
    stdout.writeln('wrote $path (${image.width}x${image.height})');
  }

  write(
    'assets/icon/app_icon.png',
    compose(source: mark, size: 1024, coverage: 0.82, whiteBackground: true),
  );
  write(
    'assets/icon/app_icon_foreground.png',
    compose(
      source: markCutout,
      size: 1024,
      coverage: 0.62,
      whiteBackground: false,
    ),
  );
  write(
    'assets/branding/presspilot_mark.png',
    compose(source: mark, size: 512, coverage: 0.86, whiteBackground: true),
  );

  // Full lockup (P-mark + wordmark + subtitle) trimmed off the black backdrop
  // to its white content, for the in-app splash / welcome hero.
  final lockX = (0.19 * src.width).round();
  final lockY = (0.15 * src.height).round();
  write(
    'assets/branding/presspilot_logo.png',
    img.copyCrop(
      src,
      x: lockX,
      y: lockY,
      width: (0.81 * src.width).round() - lockX,
      height: (0.86 * src.height).round() - lockY,
    ),
  );

  stdout.writeln('source ${src.width}x${src.height}, crop ${cropW}x$cropH');
}
