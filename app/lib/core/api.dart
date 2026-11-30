import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/report_export_native.dart'
    if (dart.library.js_interop) '../services/report_export_web.dart';

class ApiException implements Exception {
  final String message;
  final int? statusCode;
  ApiException(this.message, {this.statusCode});
  @override
  String toString() => message;
}

typedef ReportDownloadHandler =
    Future<void> Function(Uint8List bytes, String name, String mime);

/// The transport boundary. Provider credentials only exist on the server.
class Api extends ChangeNotifier {
  Api({ReportDownloadHandler? reportDownload})
    : _reportDownload = reportDownload ?? saveReport;

  final ReportDownloadHandler _reportDownload;
  String baseUrl = const String.fromEnvironment('API_BASE_URL');
  String? token;
  Map<String, dynamic>? user;
  Map<String, dynamic> health = {};
  final Dio dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 12),
      receiveTimeout: const Duration(seconds: 90),
    ),
  );
  late SharedPreferences _prefs;
  Future<void> initialize() async {
    _prefs = await SharedPreferences.getInstance();
    baseUrl =
        _prefs.getString('qingyan.server') ??
        (baseUrl.isNotEmpty
            ? baseUrl
            : (kIsWeb
                  ? Uri.base.origin
                  : defaultTargetPlatform == TargetPlatform.android
                  ? 'http://10.0.2.2:8765'
                  : 'http://127.0.0.1:8765'));
    token = _prefs.getString('qingyan.token');
    if (token != null) {
      try {
        user = Map<String, dynamic>.from(await get('/auth/me'));
      } catch (_) {
        token = null;
        await _prefs.remove('qingyan.token');
      }
    }
    await refreshHealth();
  }

  Future<void> refreshHealth() async {
    try {
      health = Map<String, dynamic>.from(await get('/health'));
    } catch (_) {
      health = {'status': 'offline'};
    }
    notifyListeners();
  }

  Future<dynamic> _request(
    String method,
    String path, {
    dynamic data,
    ResponseType? responseType,
  }) async {
    try {
      return (await dio.request(
        '$baseUrl/api$path',
        data: data,
        options: Options(
          method: method,
          responseType: responseType,
          headers: {if (token != null) 'Authorization': 'Bearer $token'},
        ),
      )).data;
    } on DioException catch (e) {
      if (e.response?.statusCode == 401 && token != null) {
        token = null;
        user = null;
        await _prefs.remove('qingyan.token');
        notifyListeners();
      }
      final detail = e.response?.data;
      if (detail is Map && detail['detail'] is String) {
        throw ApiException(
          detail['detail'] as String,
          statusCode: e.response?.statusCode,
        );
      }
      if (e.response?.statusCode == 422) {
        throw ApiException('输入格式不正确，请检查必填信息。');
      }
      if (e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.receiveTimeout) {
        throw ApiException('请求超时，请稍后重试。');
      }
      throw ApiException(
        e.response == null
            ? '无法连接服务，请确认后端已启动，并检查服务地址。'
            : '请求失败（${e.response?.statusCode}），请重试。',
      );
    }
  }

  Future<dynamic> get(String path) => _request('GET', path);
  Future<dynamic> post(String path, [Map<String, dynamic>? data]) =>
      _request('POST', path, data: data ?? {});
  Future<dynamic> patch(String path, Map<String, dynamic> data) =>
      _request('PATCH', path, data: data);
  Future<dynamic> delete(String path) => _request('DELETE', path);
  Future<Uint8List> imageContent(String id) async {
    final bytes = await _request(
      'GET',
      '/uploads/$id/content',
      responseType: ResponseType.bytes,
    );
    return Uint8List.fromList(List<int>.from(bytes));
  }

  Future<dynamic> upload(XFile file, String modality) async {
    final bytes = await file.readAsBytes();
    if (bytes.length > 10 * 1024 * 1024) {
      throw ApiException('图像不能超过 10 MB。');
    }
    return _request(
      'POST',
      '/uploads',
      data: FormData.fromMap({
        'file': MultipartFile.fromBytes(
          bytes,
          filename: file.name,
          contentType: DioMediaType('image', switch (file.name
              .split('.')
              .last
              .toLowerCase()) {
            'png' => 'png',
            'webp' => 'webp',
            _ => 'jpeg',
          }),
        ),
        'modality': modality,
      }),
    );
  }

  Future<String> transcribe(Uint8List bytes) async {
    final data = await _request(
      'POST',
      '/speech/transcribe',
      data: FormData.fromMap({
        'file': MultipartFile.fromBytes(
          bytes,
          filename: 'speech.wav',
          contentType: DioMediaType('audio', 'wav'),
        ),
      }),
    );
    return data['text'] as String;
  }

  Future<void> exportReport(String id, String format) async {
    if (!['html', 'pdf', 'markdown'].contains(format)) {
      throw ApiException('不支持的报告导出格式。');
    }
    final data = await _request(
      'GET',
      '/reports/$id/export?format=$format',
      responseType: ResponseType.bytes,
    );
    final extension = switch (format) {
      'html' => 'html',
      'pdf' => 'pdf',
      _ => 'md',
    };
    await _reportDownload(
      Uint8List.fromList(List<int>.from(data)),
      '清眼报告-$id.$extension',
      switch (format) {
        'html' => 'text/html',
        'pdf' => 'application/pdf',
        _ => 'text/markdown',
      },
    );
  }

  Uri wsUri(String path, [Map<String, String>? query]) {
    final u = Uri.parse(baseUrl);
    return u.replace(
      scheme: u.scheme == 'https' ? 'wss' : 'ws',
      path: '/api$path',
      queryParameters: {'token': token ?? '', ...?query},
    );
  }

  Future<void> _accept(dynamic result) async {
    token = result['token'];
    user = Map<String, dynamic>.from(result['user']);
    await _prefs.setString('qingyan.token', token!);
    await refreshHealth();
    notifyListeners();
  }

  Future<void> login(String username, String password) async => _accept(
    await post('/auth/login', {'username': username, 'password': password}),
  );
  Future<void> register(Map<String, dynamic> data) async =>
      _accept(await post('/auth/register', data));
  Future<void> loginSms(String phone, String code) async =>
      _accept(await post('/auth/sms/login', {'phone': phone, 'code': code}));
  Future<void> updateProfile(Map<String, dynamic> data) async {
    user = Map<String, dynamic>.from(await patch('/auth/me', data));
    notifyListeners();
  }

  Future<void> logout() async {
    await post('/auth/logout');
    token = null;
    user = null;
    await _prefs.remove('qingyan.token');
    notifyListeners();
  }

  Future<void> configure(String url) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null ||
        !['http', 'https'].contains(uri.scheme) ||
        uri.host.isEmpty ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        uri.hasQuery ||
        uri.userInfo.isNotEmpty) {
      throw ApiException('请输入完整服务地址，例如 http://127.0.0.1:8765');
    }
    final next = url.trim().replaceAll(RegExp(r'/+$'), '');
    if (next != baseUrl) {
      token = null;
      user = null;
      await _prefs.remove('qingyan.token');
    }
    baseUrl = next;
    await _prefs.setString('qingyan.server', baseUrl);
    await refreshHealth();
  }
}
