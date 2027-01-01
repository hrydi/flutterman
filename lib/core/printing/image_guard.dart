import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../protocol.dart';

/// Memeriksa gambar dari situs sebelum pustaka gambar membongkarnya di memori.
///
/// PNG dan JPEG beberapa ratus KB bisa mengembang menjadi gigabyte. Batas ini
/// cukup untuk A4 600 dpi.
const maxImagePixels = 40 * 1000 * 1000;

/// Mengembalikan gambar yang aman didekode, atau melempar [BridgeException].
Uint8List guardImage(Uint8List image) {
  if (image.length > 8 && image[0] == 0x89) return _guardPng(image);
  _guardJpeg(image);
  return image;
}

BridgeException _invalid(String message) =>
    BridgeException(ErrorCode.badRequest, message);

void _checkSize(int width, int height) {
  if (width <= 0 || height <= 0) throw _invalid('Gambar rusak.');
  if (width > maxImagePixels ~/ height) {
    throw _invalid('Gambar terlalu besar, maksimal 40 megapiksel.');
  }
}

/// PNG disusun ulang hanya dari chunk yang perlu untuk menggambar, sehingga
/// metadata terkompresi (iCCP, zTXt) dan header ganda tidak ikut diproses.
Uint8List _guardPng(Uint8List png) {
  const kept = {'IHDR', 'PLTE', 'tRNS', 'IDAT', 'IEND'};
  final data = ByteData.sublistView(png);
  final output = BytesBuilder(copy: false)
    ..add(Uint8List.sublistView(png, 0, 8));
  final counter = _InflateCounter();
  final inflater = ZLibDecoder().startChunkedConversion(counter);
  var offset = 8;
  var sawHeader = false;
  try {
    while (offset + 12 <= png.length) {
      final length = data.getUint32(offset);
      final end = offset + 12 + length;
      if (end > png.length) throw _invalid('Gambar PNG terpotong.');
      final type = latin1.decode(
        Uint8List.sublistView(png, offset + 4, offset + 8),
      );
      final isHeader = type == 'IHDR';
      if (isHeader == sawHeader || isHeader && length != 13) {
        throw _invalid('Gambar PNG rusak.');
      }
      if (isHeader) {
        sawHeader = true;
        counter.limit = _pngDataLimit(data, offset + 8);
      } else if (type == 'IDAT') {
        inflater.add(Uint8List.sublistView(png, offset + 8, end - 4));
      }
      if (kept.contains(type)) {
        output.add(Uint8List.sublistView(png, offset, end));
      }
      offset = end;
      if (type == 'IEND') return output.takeBytes();
    }
  } on FormatException {
    throw _invalid('Gambar PNG rusak.');
  }
  throw _invalid('Gambar PNG terpotong.');
}

int _pngDataLimit(ByteData data, int header) {
  final width = data.getUint32(header);
  final height = data.getUint32(header + 4);
  _checkSize(width, height);
  final depth = data.getUint8(header + 8);
  final channels = switch (data.getUint8(header + 9)) {
    0 || 3 => 1,
    2 => 3,
    4 => 2,
    6 => 4,
    _ => throw _invalid('Gambar PNG rusak.'),
  };
  if (!const {1, 2, 4, 8, 16}.contains(depth)) {
    throw _invalid('Gambar PNG rusak.');
  }
  final row = (width * channels * depth + 7) ~/ 8 + 1;
  // Kelonggaran untuk byte filter dan pembulatan pada PNG interlaced.
  return row * height + 16 * (width + height) + 1024;
}

class _InflateCounter extends ByteConversionSink {
  int limit = 0;
  int _total = 0;

  @override
  void add(List<int> chunk) {
    _total += chunk.length;
    if (_total > limit) throw _invalid('Isi gambar melebihi ukurannya.');
  }

  @override
  void close() {}
}

void _guardJpeg(Uint8List jpeg) {
  final data = ByteData.sublistView(jpeg);
  var offset = 2;
  while (offset + 4 <= jpeg.length) {
    if (jpeg[offset] != 0xff) throw _invalid('Gambar JPEG rusak.');
    final marker = jpeg[offset + 1];
    if (marker == 0xff) {
      offset++; // byte pengisi
      continue;
    }
    if (marker == 0x01 || marker >= 0xd0 && marker <= 0xd8) {
      offset += 2; // penanda tanpa isi
      continue;
    }
    final isFrame =
        marker >= 0xc0 &&
        marker <= 0xcf &&
        !const {0xc4, 0xc8, 0xcc}.contains(marker);
    if (isFrame) {
      if (offset + 9 > jpeg.length) break;
      _checkSize(data.getUint16(offset + 7), data.getUint16(offset + 5));
      return;
    }
    if (marker == 0xda || marker == 0xd9) break; // data sebelum ukuran
    offset += 2 + data.getUint16(offset + 2);
  }
  throw _invalid('Gambar JPEG rusak.');
}
