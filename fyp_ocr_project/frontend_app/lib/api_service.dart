// api_service.dart
//
// HTTP client for the FastAPI backend (backend_api/main.py).
//
//   POST {baseUrl}/api/v1/ocr/stream   multipart "file", "language", "ai_correct"
//                                      -> NDJSON event stream
//   POST {baseUrl}/api/v1/ocr          same fields -> final JSON
//   POST {baseUrl}/api/v1/summarize    JSON {"text"} -> {"summary"} (Khulasa)
//   GET  {baseUrl}/health
//
// Also contains the typed models for the JSON the backend returns, so the UI
// never touches raw maps.

// Future, Stream, timeout ke liye
import 'dart:async';
// JSON aur UTF-8
import 'dart:convert';
// File aur network errors
import 'dart:io';

// http package
import 'package:http/http.dart' as http;

/// Thrown for any failure talking to the backend; [message] is user-facing.
// server se baat mein koi bhi ghalti - message user ko dikhane layak
class ApiException implements Exception {
  // message aur (agar ho) HTTP status code
  ApiException(this.message, {this.statusCode});

  // user ko dikhane wala message
  final String message;
  // HTTP status code (ho sakta hai na ho)
  final int? statusCode;

  // default toString badal rahe hain
  @override
  // error ka text
  String toString() =>
      statusCode == null ? message : 'HTTP $statusCode: $message';
}

// --------------------------------------------------------------------------
// Models (mirror the Pydantic models in backend_api/main.py)
// --------------------------------------------------------------------------

/// Axis-aligned box in pixels of the uploaded image.
// BBox: photo par ek box (pixels mein)
class BBox {
  // chaar kinare
  const BBox(this.x1, this.y1, this.x2, this.y2);

  // JSON list [x1, y1, x2, y2] se BBox banana
  factory BBox.fromJson(List<dynamic> json) => BBox(
        (json[0] as num).toDouble(),
        (json[1] as num).toDouble(),
        (json[2] as num).toDouble(),
        (json[3] as num).toDouble(),
      );

  // bayan, upar, dayan, neeche
  final double x1, y1, x2, y2;

  // wapas JSON list
  List<double> toJson() => [x1, y1, x2, y2];
}

/// One engine's reading of a cell (kept to show how the router decided).
// EngineCandidate: ek engine ne cell ko kya parha
class EngineCandidate {
  // text aur confidence
  const EngineCandidate({required this.text, required this.confidence});

  // JSON se banana
  factory EngineCandidate.fromJson(Map<String, dynamic> json) =>
      EngineCandidate(
        // text (na ho to khaali)
        text: json['text'] as String? ?? '',
        // confidence (na ho to 0)
        confidence: (json['confidence'] as num?)?.toDouble() ?? 0,
      );

  // parha hua text
  final String text;

  /// 0-100.
  // 0-100
  final double confidence;

  // wapas JSON
  Map<String, dynamic> toJson() => {'text': text, 'confidence': confidence};
}

/// One auto-cropped text box: a line, part of a line or a table cell.
// OcrCell: ek text box (line, line ka hissa ya table ka khana)
class OcrCell {
  // saari values zaroori
  const OcrCell({
    required this.bbox,
    required this.column,
    required this.text,
    required this.language,
    required this.engine,
    required this.confidence,
    required this.candidates,
  });

  // server ke JSON se OcrCell banana
  factory OcrCell.fromJson(Map<String, dynamic> json) => OcrCell(
        // box
        bbox: BBox.fromJson(json['bbox'] as List<dynamic>),
        // table column
        column: json['column'] as int? ?? 0,
        // text
        text: json['text'] as String? ?? '',
        // zabaan
        language: json['language'] as String? ?? 'unknown',
        // engine
        engine: json['engine'] as String? ?? '',
        // confidence
        confidence: (json['confidence'] as num?)?.toDouble() ?? 0,
        // dono engines ke nateeje map mein
        candidates: (json['candidates'] as Map<String, dynamic>? ?? {}).map(
          (k, v) => MapEntry(k, EngineCandidate.fromJson(v as Map<String, dynamic>)),
        ),
      );

  // box
  final BBox bbox;

  /// Table column, 0 = right-most.
  // column number
  final int column;
  // text
  final String text;

  /// "urdu" | "arabic" | "unknown"
  // zabaan
  final String language;

  /// "UTRNet" | "PaddleOCR" | "" (empty = not read yet)
  // engine ka naam
  final String engine;

  /// 0-100, confidence of the accepted engine.
  // confidence 0-100
  final double confidence;

  /// Keyed by language ("urdu", "arabic").
  // zabaan ke hisaab se nateeje
  final Map<String, EngineCandidate> candidates;

  /// True once the backend has read this cell.
  // server ne yeh cell parh liya?
  bool get isRead => candidates.isNotEmpty;

  // wapas JSON (book save karne ke liye)
  Map<String, dynamic> toJson() => {
        'bbox': bbox.toJson(),
        'column': column,
        'text': text,
        'language': language,
        'engine': engine,
        'confidence': confidence,
        'candidates': candidates.map((k, v) => MapEntry(k, v.toJson())),
      };
}

/// Cells on one printed line, in right-to-left reading order.
// OcrRow: ek printed line ke cells (daayein se bayein)
class OcrRow {
  // box, bullet hai ya nahi, cells
  OcrRow({required this.bbox, required this.isBullet, required this.cells});

  // JSON se row
  factory OcrRow.fromJson(Map<String, dynamic> json) => OcrRow(
        // box
        bbox: BBox.fromJson(json['bbox'] as List<dynamic>),
        // bullet
        isBullet: json['is_bullet'] as bool? ?? false,
        // cells ki list
        cells: (json['cells'] as List<dynamic>? ?? [])
            .map((e) => OcrCell.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  // row ka box
  final BBox bbox;
  // bullet wali line?
  final bool isBullet;

  /// Mutable: cells are replaced one by one while the page is streamed.
  // cells (stream ke dauraan ek ek karke badalte hain)
  final List<OcrCell> cells;

  // wapas JSON
  Map<String, dynamic> toJson() => {
        'bbox': bbox.toJson(),
        'is_bullet': isBullet,
        'cells': [for (final c in cells) c.toJson()],
      };
}

/// A layout block: paragraph, title, list or table.
// OcrBlock: paragraph, title, list ya table
class OcrBlock {
  // saari values
  OcrBlock({
    required this.id,
    required this.type,
    required this.bbox,
    required this.columns,
    required this.language,
    required this.rows,
  });

  // JSON se block
  factory OcrBlock.fromJson(Map<String, dynamic> json) => OcrBlock(
        // id
        id: json['id'] as int,
        // qisam
        type: json['type'] as String? ?? 'Text',
        // box
        bbox: BBox.fromJson(json['bbox'] as List<dynamic>),
        // columns
        columns: json['columns'] as int? ?? 1,
        // zabaan
        language: json['language'] as String? ?? 'unknown',
        // rows
        rows: (json['rows'] as List<dynamic>? ?? [])
            .map((e) => OcrRow.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  // block number
  final int id;

  /// "Text" | "Title" | "List" | "Table"
  // qisam
  final String type;
  // box
  final BBox bbox;

  /// Number of table columns (1 for text).
  // table columns
  final int columns;

  /// "urdu" | "arabic" | "mixed" | "unknown"
  // zabaan
  final String language;
  // rows
  final List<OcrRow> rows;

  // table hai?
  bool get isTable => type == 'Table';

  // wapas JSON
  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type,
        'bbox': bbox.toJson(),
        'columns': columns,
        'language': language,
        'rows': [for (final r in rows) r.toJson()],
      };

  /// Text of one row: table columns joined by TAB, otherwise by spaces.
  // ek row ka text (table mein columns TAB se)
  String rowText(OcrRow row) {
    // aam text
    if (!isTable) {
      // cells space se jore
      return row.cells.where((c) => c.text.isNotEmpty).map((c) => c.text).join(' ');
    }
    // har column ki khaali jagah
    final slots = List<String>.filled(columns < 1 ? 1 : columns, '');
    // har cell
    for (final c in row.cells) {
      // khaali ya ghalat column chhodo
      if (c.text.isEmpty || c.column >= slots.length) continue;
      // column mein text jorna
      slots[c.column] = slots[c.column].isEmpty ? c.text : '${slots[c.column]} ${c.text}';
    }
    // TAB se jor kar aakhri TABs hatana
    return slots.join('\t').replaceAll(RegExp(r'\t+$'), '');
  }
}

/// A (possibly still streaming) page result.
// OcrResult: ek page ka nateeja (stream ke dauraan adhoora bhi)
class OcrResult {
  // saari values
  OcrResult({
    required this.requestId,
    required this.imageWidth,
    required this.imageHeight,
    required this.rotation,
    required this.skewAngle,
    required this.layoutEngine,
    required this.blocks,
    required this.formattedText,
    required this.processingMs,
    required this.totalCells,
    this.aiCorrection = 'off',
    this.markdown = '',
  });

  // server ke JSON se OcrResult
  factory OcrResult.fromJson(Map<String, dynamic> json) {
    // photo ka size
    final image = json['image'] as Map<String, dynamic>;
    // blocks
    final blocks = (json['blocks'] as List<dynamic>? ?? [])
        .map((e) => OcrBlock.fromJson(e as Map<String, dynamic>))
        .toList();
    // nateeja banana
    return OcrResult(
      // request id
      requestId: json['request_id'] as String? ?? '',
      // photo chaudai
      imageWidth: (image['width'] as num).toDouble(),
      // photo unchai
      imageHeight: (image['height'] as num).toDouble(),
      // ghumao
      rotation: json['rotation'] as int? ?? 0,
      // tilt
      skewAngle: (json['skew_angle'] as num?)?.toDouble() ?? 0,
      // layout engine
      layoutEngine: json['layout_engine'] as String? ?? '',
      // blocks
      blocks: blocks,
      // kacha text
      formattedText: json['formatted_text'] as String? ?? '',
      // waqt
      processingMs: json['processing_ms'] as int? ?? 0,
      aiCorrection: json['ai_correction'] as String? ?? 'off',
      // Markdown
      markdown: json['markdown'] as String? ?? '',
      // kul cells (na ho to gin lo)
      totalCells: json['total_cells'] as int? ??
          blocks.fold<int>(0, (n, b) => n + b.rows.fold<int>(0, (m, r) => m + r.cells.length)),
    );
  }

  // request id
  final String requestId;
  // photo chaudai
  final double imageWidth;
  // photo unchai
  final double imageHeight;

  /// Degrees (CCW) the backend turned the photo to make the page upright.
  // page ko seedha karne ka ghumao
  final int rotation;
  // tilt
  final double skewAngle;
  // layout engine
  final String layoutEngine;
  // blocks
  final List<OcrBlock> blocks;

  /// Final page text from the backend (empty while streaming).
  // aakhri text (stream ke dauraan khaali)
  final String formattedText;
  // kitne milliseconds lage
  final int processingMs;

  /// Gemini model that corrected the rough draft, "off", or
  /// `failed: <reason>` (rough draft only).
  final String aiCorrection;

  /// The final page as Markdown from the server: corrected by the vision
  /// model when [isCorrected], else the rough draft as Markdown.
  // page Markdown mein
  final String markdown;

  /// True if the vision model corrected the rough draft into [markdown].
  bool get isCorrected => aiCorrection.startsWith('gemini') && markdown.trim().isNotEmpty;

  // kul cells
  final int totalCells;

  // saare cells ek list mein
  Iterable<OcrCell> get cells => blocks.expand((b) => b.rows).expand((r) => r.cells);

  // kitne cells parhe ja chuke
  int get readCells => cells.where((c) => c.isRead).length;

  /// Same shape as the backend's JSON, so [OcrResult.fromJson] reads it back
  /// (used to save books on the phone).
  // wapas JSON (phone par book save karne ke liye)
  Map<String, dynamic> toJson() => {
        'request_id': requestId,
        'image': {'width': imageWidth, 'height': imageHeight},
        'rotation': rotation,
        'skew_angle': skewAngle,
        'layout_engine': layoutEngine,
        'blocks': [for (final b in blocks) b.toJson()],
        'formatted_text': formattedText,
        'processing_ms': processingMs,
        'ai_correction': aiCorrection,
        'markdown': markdown,
        'total_cells': totalCells,
      };

  /// Page text built from what has been read so far (same rules as the
  /// backend: blank line between blocks, TAB between table columns).
  // ab tak jo parha us se page ka text
  String currentText() {
    // aakhri text mil chuka ho to wahi
    if (formattedText.isNotEmpty) return formattedText;
    // warna blocks se banana
    return blocks
        .map((b) => b.rows
            .where((r) => b.rowText(r).trim().isNotEmpty)
            .map((r) => r.isBullet ? '• ${b.rowText(r)}' : b.rowText(r))
            .join('\n'))
        // khaali hata kar
        .where((t) => t.isNotEmpty)
        // blocks ke beech khaali line
        .join('\n\n');
  }
}

/// Events of POST /api/v1/ocr/stream.
// stream ke events ki base class
sealed class OcrEvent {
  // constructor
  const OcrEvent();
}

/// Page structure is known (boxes found); no text yet.
// LayoutEvent: boxes mil gaye, text abhi nahi
class LayoutEvent extends OcrEvent {
  // constructor
  const LayoutEvent(this.result);
  // page ka nateeja
  final OcrResult result;
}

/// One cell has been read.
// CellEvent: ek cell parh liya gaya
class CellEvent extends OcrEvent {
  // block, row, cell ka number aur cell
  const CellEvent(this.block, this.row, this.index, this.cell);
  // jagah
  final int block, row, index;
  // parha hua cell
  final OcrCell cell;
}

/// The server moved to another stage: "ai_correcting" = the rough draft
/// is done and the vision model is correcting it.
// StatusEvent: server agle marhale mein
class StatusEvent extends OcrEvent {
  // constructor
  const StatusEvent(this.stage);
  // marhale ka naam
  final String stage;
}

/// Whole page finished (noise removed, bullets marked, final text).
// DoneEvent: poora page tayyar
class DoneEvent extends OcrEvent {
  // constructor
  const DoneEvent(this.result);
  // aakhri nateeja
  final OcrResult result;
}

// --------------------------------------------------------------------------
// Client
// --------------------------------------------------------------------------

class ApiService {
  ApiService({
    required String baseUrl,
    http.Client? client,
    this.timeout = const Duration(seconds: 300),
  })  : baseUrl = _normalise(baseUrl),
        _client = _withApiKey(client ?? http.Client());

  /// Shared key for a server that has API_KEY set (e.g. the VPS):
  /// `flutter build apk --dart-define=API_KEY=...`. Empty = no header.
  static const String apiKey = String.fromEnvironment('API_KEY');

  static http.Client _withApiKey(http.Client inner) =>
      apiKey.isEmpty ? inner : _ApiKeyClient(inner, apiKey);

  /// Default backend address. 10.0.2.2 is the host machine as seen from the
  /// Android emulator. On a real phone use the PC's LAN IP, e.g.
  /// `flutter run --dart-define=API_BASE_URL=http://192.168.1.20:8000`.
  static const String defaultBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://10.0.2.2:8000',
  );

  final String baseUrl;

  /// Longest silence allowed between two streamed events / for a whole
  /// non-streamed request (OCR runs on the server's CPU).
  final Duration timeout;
  final http.Client _client;

  /// A server on the internet (e.g. a Hugging Face Space), not on the Wi-Fi.
  bool get isInternet => baseUrl.startsWith('https://');

  /// Shown when an internet server is asleep and starting up again.
  static const wakingUp = 'The server is waking up. After a pause the first request can take '
      '1-2 minutes - please try again shortly.';

  String get _noAnswer => isInternet ? wakingUp : 'The server did not respond. Is it running?';

  static String _normalise(String url) {
    final u = url.trim();
    return u.endsWith('/') ? u.substring(0, u.length - 1) : u;
  }

  /// Returns true if the backend answers GET /health with status "ok".
  Future<bool> healthCheck() async {
    try {
      final res = await _client
          .get(Uri.parse('$baseUrl/health'))
          // An internet server answers more slowly than one on the Wi-Fi.
          .timeout(Duration(seconds: isInternet ? 15 : 5));
      if (res.statusCode != 200) return false;
      final body = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
      return body['status'] == 'ok';
    } catch (_) {
      return false;
    }
  }

  Future<http.StreamedResponse> _post(
      String path, File image, String language, bool aiCorrect) async {
    final request = http.MultipartRequest('POST', Uri.parse('$baseUrl$path'))
      ..fields['language'] = language
      ..fields['ai_correct'] = aiCorrect.toString()
      ..files.add(await http.MultipartFile.fromPath('file', image.path));
    try {
      // Through a tunnel the reply may only start once the page is read
      // (the tunnel can hold back a streamed reply), so wait longer there.
      final response = await _client.send(request).timeout(Duration(seconds: isInternet ? 300 : 60));
      if (response.statusCode != 200) {
        final body = await response.stream.bytesToString();
        throw ApiException(_errorDetail(body, response.statusCode), statusCode: response.statusCode);
      }
      return response;
    } on TimeoutException {
      throw ApiException(_noAnswer);
    } on SocketException catch (e) {
      throw ApiException('Cannot reach the server at $baseUrl (${e.message}).');
    } on http.ClientException catch (e) {
      throw ApiException('Network error: ${e.message}');
    }
  }

  /// Uploads the whole page photo and yields results as the server reads
  /// them, in reading order.
  ///
  /// [language]: "mixed" (both engines + confidence router), "urdu" (UTRNet
  /// only) or "arabic" (PaddleOCR only). [aiCorrect]: Gemini reads the page
  /// (text, boxes and layout); the server falls back to its local OCR.
  Stream<OcrEvent> scanStream(File image,
      {String language = 'mixed', bool aiCorrect = true}) async* {
    final response = await _post('/api/v1/ocr/stream', image, language, aiCorrect);
    final lines = response.stream
        .transform(utf8.decoder) // Urdu/Arabic: always decode as UTF-8
        .transform(const LineSplitter())
        .timeout(timeout, onTimeout: (sink) {
      sink.addError(ApiException('The server stopped responding.'));
      sink.close();
    });
    try {
      await for (final line in lines) {
        if (line.trim().isEmpty) continue;
        final json = jsonDecode(line) as Map<String, dynamic>;
        switch (json['event']) {
          case 'layout':
            yield LayoutEvent(OcrResult.fromJson(json));
          case 'cell':
            yield CellEvent(json['block'] as int, json['row'] as int, json['cell'] as int,
                OcrCell.fromJson(json));
          case 'status':
            yield StatusEvent(json['stage'] as String? ?? '');
          case 'done':
            yield DoneEvent(OcrResult.fromJson(json));
          case 'error':
            throw ApiException(json['detail'] as String? ?? 'OCR failed on the server.');
        }
      }
    } on http.ClientException catch (e) {
      throw ApiException('Connection lost: ${e.message}');
    }
  }

  /// Non-streaming variant: returns the finished page.
  Future<OcrResult> scanImage(File image,
      {String language = 'mixed', bool aiCorrect = true}) async {
    final response = await _post('/api/v1/ocr', image, language, aiCorrect);
    final body = await response.stream.bytesToString().timeout(timeout);
    try {
      return OcrResult.fromJson(jsonDecode(body) as Map<String, dynamic>);
    } catch (e) {
      throw ApiException('Unexpected response from server: $e');
    }
  }

  /// Corrects a part of a page the user selected: the photo + the rough
  /// text of the selection go to the server's vision model. Returns
  /// (corrected Markdown, model name).
  Future<(String, String)> correctSelection(File image, String roughText) async {
    final request = http.MultipartRequest('POST', Uri.parse('$baseUrl/api/v1/correct'))
      ..fields['rough_text'] = roughText
      ..files.add(await http.MultipartFile.fromPath('file', image.path));
    try {
      final response = await _client.send(request).timeout(const Duration(seconds: 120));
      final body = await response.stream.bytesToString();
      if (response.statusCode != 200) {
        throw ApiException(_errorDetail(body, response.statusCode), statusCode: response.statusCode);
      }
      final json = jsonDecode(body) as Map<String, dynamic>;
      return (json['markdown'] as String, json['ai_correction'] as String? ?? '');
    } on TimeoutException {
      throw ApiException(_noAnswer);
    } on SocketException catch (e) {
      throw ApiException('Cannot reach the server at $baseUrl (${e.message}).');
    } on http.ClientException catch (e) {
      throw ApiException('Network error: ${e.message}');
    }
  }

  /// Khulasa: a 3-4 point Urdu summary (Markdown bullets) of [text].
  Future<String> summarize(String text) => _network(() async {
        final res = await _client
            .post(Uri.parse('$baseUrl/api/v1/summarize'),
                headers: {'Content-Type': 'application/json; charset=utf-8'},
                body: jsonEncode({'text': text}))
            .timeout(const Duration(seconds: 120));
        final body = utf8.decode(res.bodyBytes);
        if (res.statusCode != 200) {
          throw ApiException(_errorDetail(body, res.statusCode), statusCode: res.statusCode);
        }
        return (jsonDecode(body) as Map<String, dynamic>)['summary'] as String;
      });

  /// Runs a request and turns network failures into user-facing messages.
  Future<T> _network<T>(Future<T> Function() request) async {
    try {
      return await request();
    } on TimeoutException {
      throw ApiException(_noAnswer);
    } on SocketException catch (e) {
      throw ApiException('Cannot reach the server at $baseUrl (${e.message}).');
    } on http.ClientException catch (e) {
      throw ApiException('Network error: ${e.message}');
    }
  }

  /// Reports an app error to the server log (POST /api/v1/log), so it can
  /// be looked into without the phone. Never throws.
  /// Sends the user's feedback to the server log. True if it arrived.
  Future<bool> sendFeedback(String message) async {
    try {
      final resp = await _client.post(Uri.parse('$baseUrl/api/v1/log'), body: {
        'where': 'feedback',
        'message': message.length > 3900 ? message.substring(0, 3900) : message,
      }).timeout(const Duration(seconds: 8));
      return resp.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  Future<void> reportError(String where, String message) async {
    try {
      await _client.post(Uri.parse('$baseUrl/api/v1/log'), body: {
        'where': where,
        'message': message.length > 3900 ? message.substring(0, 3900) : message,
      }).timeout(const Duration(seconds: 5));
    } catch (_) {
      // The report is best effort.
    }
  }

  /// Extracts FastAPI's {"detail": ...} message when present.
  /// The server's own message; a 502/503/504 page that is not from the
  /// server itself (the host's page while the server starts) means it is
  /// waking up.
  static String _errorDetail(String body, [int? status]) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['detail'] != null) {
        return decoded['detail'].toString();
      }
    } catch (_) {
      // Not JSON - fall through.
    }
    if (status == 502 || status == 503 || status == 504) return wakingUp;
    return body.isEmpty ? 'Unknown server error' : body;
  }

  void dispose() => _client.close();
}

/// Adds the X-API-Key header to every request (the server checks it only
/// when its API_KEY is set).
class _ApiKeyClient extends http.BaseClient {
  _ApiKeyClient(this._inner, this._key);

  final http.Client _inner;
  final String _key;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    request.headers['X-API-Key'] = _key;
    return _inner.send(request);
  }

  @override
  void close() => _inner.close();
}
