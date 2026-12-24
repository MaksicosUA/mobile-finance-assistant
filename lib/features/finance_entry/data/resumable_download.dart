import 'dart:io';

import 'package:dio/dio.dart';

/// How long the line may be silent before a download gives up on it.
///
/// Longer than for a question the app asks: a slow line that is still bringing
/// a file is worth waiting for, and nobody is kept from anything meanwhile.
const Duration downloadSilence = Duration(seconds: 60);

/// Brings the file at [address] to [savePath], going on from what is there.
///
/// Whatever arrives is kept when the line breaks, so the next call has less to
/// do (issue 0017). Whether the pieces make the right file is for the caller to
/// check: here they are only put in their places.
///
/// Throws what broke the line, or a [FormatException] when the server answers
/// with something other than the rest that was asked for. The part is removed
/// then, because it cannot be trusted to belong to what the server has.
Future<void> continueDownload(
  Dio dio,
  Uri address, {
  required String savePath,
  required Map<String, Object> headers,
  required void Function(int received, int total) onProgress,
}) async {
  final file = File(savePath);
  final have = file.existsSync() ? file.lengthSync() : 0;
  final response = await dio.getUri<ResponseBody>(
    address,
    options: Options(
      responseType: ResponseType.stream,
      receiveTimeout: downloadSilence,
      followRedirects: false,
      maxRedirects: 0,
      validateStatus: _accepted.contains,
      headers: <String, Object>{
        ...headers,
        // Bytes are counted here, so they have to be the file's own.
        HttpHeaders.acceptEncodingHeader: 'identity',
        if (have > 0) HttpHeaders.rangeHeader: 'bytes=$have-',
      },
    ),
  );
  final body = response.data!;
  final goesOn = response.statusCode == HttpStatus.partialContent;
  if (response.statusCode != HttpStatus.ok &&
      !(goesOn && _startOf(response) == have)) {
    await body.stream.listen(null).cancel();
    if (have > 0) file.deleteSync();
    throw const FormatException('Not the rest that was asked for.');
  }

  // A server that sends everything after all is taken at its word.
  var received = goesOn ? have : 0;
  final total = received + body.contentLength;
  final output = await file.open(
    mode: goesOn ? FileMode.writeOnlyAppend : FileMode.writeOnly,
  );
  try {
    await for (final chunk in body.stream) {
      await output.writeFrom(chunk);
      received += chunk.length;
      onProgress(received, total);
    }
  } finally {
    await output.close();
  }
}

const Set<int?> _accepted = {
  HttpStatus.ok,
  HttpStatus.partialContent,
  HttpStatus.requestedRangeNotSatisfiable,
};

/// Where the part the server sent begins: 10 in `bytes 10-29/30`.
int? _startOf(Response<ResponseBody> response) {
  final range = response.headers.value(HttpHeaders.contentRangeHeader) ?? '';
  final start = RegExp(r'^bytes (\d+)-').firstMatch(range)?.group(1);
  return start == null ? null : int.tryParse(start);
}
