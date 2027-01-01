import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Membatasi data masuk sebelum WebSocket menampungnya di memori.
///
/// `maxPayloadLength` bawaan Dart berlaku per frame, sehingga pesan yang
/// dipecah menjadi banyak frame lolos. Di sini yang dihitung adalah pesan utuh,
/// dan sebelum [authenticated] seluruh byte koneksi.
class SocketGuard {
  SocketGuard({required this.maxAuthBytes, required this.maxMessageBytes});

  final int maxAuthBytes;
  final int maxMessageBytes;

  /// Dipanggil sekali. Setelah itu semua data masuk dibuang.
  void Function()? onExceeded;
  bool authenticated = false;

  bool _tripped = false;
  int _beforeAuth = 0;
  int _message = 0;

  // Keadaan pengurai header frame (RFC 6455 bagian 5.2).
  final _header = BytesBuilder();
  int _payloadLeft = 0;

  bool _accept(Uint8List chunk) {
    if (_tripped) return false;
    if (!authenticated) _beforeAuth += chunk.length;
    if (_beforeAuth > maxAuthBytes && !authenticated || !_scan(chunk)) {
      _tripped = true;
      onExceeded?.call();
      return false;
    }
    return true;
  }

  bool _scan(Uint8List chunk) {
    var offset = 0;
    while (offset < chunk.length) {
      if (_payloadLeft > 0) {
        final skip = chunk.length - offset;
        final step = skip < _payloadLeft ? skip : _payloadLeft;
        _payloadLeft -= step;
        offset += step;
        continue;
      }
      _header.addByte(chunk[offset++]);
      if (_header.length < 2) continue;
      final header = _header.toBytes();
      final length7 = header[1] & 0x7f;
      final extended = switch (length7) {
        126 => 2,
        127 => 8,
        _ => 0,
      };
      final masked = header[1] & 0x80 != 0;
      if (header.length < 2 + extended + (masked ? 4 : 0)) continue;

      var length = extended == 0 ? length7 : 0;
      for (var i = 0; i < extended; i++) {
        length = (length << 8) | header[2 + i];
      }
      _header.clear();
      _payloadLeft = length;

      final isControl = header[0] & 0x08 != 0;
      if (isControl) continue;
      // Negatif berarti panjang 64 bit dengan bit teratas menyala.
      if (length < 0 || length > maxMessageBytes) return false;
      _message += length;
      if (_message > maxMessageBytes) return false;
      final isFinal = header[0] & 0x80 != 0;
      if (isFinal) _message = 0;
    }
    return true;
  }
}

/// [Socket] yang data masuknya melewati [SocketGuard].
class GuardedSocket extends StreamView<Uint8List> implements Socket {
  GuardedSocket(this._socket, SocketGuard guard)
    : super(_socket.where(guard._accept));

  final Socket _socket;

  @override
  Encoding get encoding => _socket.encoding;
  @override
  set encoding(Encoding value) => _socket.encoding = value;
  @override
  void add(List<int> data) => _socket.add(data);
  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      _socket.addError(error, stackTrace);
  @override
  Future<dynamic> addStream(Stream<List<int>> stream) =>
      _socket.addStream(stream);
  @override
  void write(Object? object) => _socket.write(object);
  @override
  void writeAll(Iterable<dynamic> objects, [String separator = '']) =>
      _socket.writeAll(objects, separator);
  @override
  void writeCharCode(int charCode) => _socket.writeCharCode(charCode);
  @override
  void writeln([Object? object = '']) => _socket.writeln(object);
  @override
  Future<dynamic> flush() => _socket.flush();
  @override
  Future<dynamic> close() => _socket.close();
  @override
  Future<dynamic> get done => _socket.done;
  @override
  void destroy() => _socket.destroy();
  @override
  bool setOption(SocketOption option, bool enabled) =>
      _socket.setOption(option, enabled);
  @override
  Uint8List getRawOption(RawSocketOption option) =>
      _socket.getRawOption(option);
  @override
  void setRawOption(RawSocketOption option) => _socket.setRawOption(option);
  @override
  int get port => _socket.port;
  @override
  int get remotePort => _socket.remotePort;
  @override
  InternetAddress get address => _socket.address;
  @override
  InternetAddress get remoteAddress => _socket.remoteAddress;
}
