import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
// ignore: deprecated_member_use -- Flutter 3.50 mendepresiasi material.dart (pengganti: package:material_ui), tapi API-nya masih jalan; ignore ini supaya `flutter analyze` lolos.
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'services/ai_exchange.dart';
import 'services/ai_models.dart';
import 'services/ai_provider.dart';
import 'services/ai_sort.dart';
import 'services/detector.dart';
import 'services/exporter.dart';
import 'services/translator.dart';
import 'services/zip_service.dart';

const String _apiKeyPref = 'gemini_api_key';
const String _modelPref = 'gemini_model';
const String _providerPref = 'ai_provider'; // 'gemini' | 'openai'
const String _openAiPresetPref = 'openai_preset';
const String _openAiBaseUrlPref = 'openai_base_url';
const String _openAiKeyPref = 'openai_api_key';
const String _openAiModelPref = 'openai_model';

String _mimeTypeFor(String fileName) {
  switch (fileName.toLowerCase().split('.').last) {
    case 'xml':
      return 'text/xml';
    case 'json':
      return 'application/json';
    case 'txt':
      return 'text/plain';
    case 'csv':
      return 'text/csv';
    case 'zip':
      return 'application/zip';
    default:
      return 'application/octet-stream';
  }
}

void main() {
  runApp(const DialogExtractorApp());
}

class DialogExtractorApp extends StatelessWidget {
  const DialogExtractorApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Dialog Extractor',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal),
        useMaterial3: true,
      ),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int _step = 0;

  // Input
  String? _inputName;
  bool _isZip = false;
  Map<String, List<int>>? _zipFiles; // nama -> bytes (kalau input ZIP)
  Map<String, String>? _textFiles; // nama -> isi teks

  // Hasil deteksi & pilah
  List<DetectedItem> _items = [];
  Set<int> _dialogIds = {};
  bool _sorted = false;

  // Draft & terjemahan
  Map<int, String> _translations = {};
  AiImportResult? _lastImport;

  // Status
  String _status = '';
  String? _error;
  bool _busy = false;
  double _progress = 0;

  // API key Gemini (hanya tersimpan lokal di HP).
  final TextEditingController _keyController = TextEditingController();
  String _apiKey = '';

  // Model Gemini yang dipakai (pilah + terjemah). Bisa diganti user di
  // Langkah 2: pilih dari daftar, muat daftar dari Google, atau ketik
  // nama model apa saja. Tersimpan lokal di HP.
  final TextEditingController _modelController = TextEditingController();
  String _model = AiModels.defaultModel;
  List<String> _availableModels = AiModels.presetModels;
  bool _loadingModels = false;

  // Penyedia AI: 'gemini' atau 'openai' (AI lain OpenAI-compatible).
  String _provider = 'gemini';

  // Pengaturan AI lain (Groq, OpenRouter, DeepSeek, ChatGPT, ...).
  final TextEditingController _openAiBaseUrlController =
      TextEditingController();
  final TextEditingController _openAiKeyController = TextEditingController();
  final TextEditingController _openAiModelController =
      TextEditingController();
  String _openAiPreset = AiProvider.openAiPresets.first.label;
  String _openAiBaseUrl = AiProvider.openAiPresets.first.baseUrl;
  String _openAiKey = '';
  String _openAiModel = AiProvider.openAiPresets.first.exampleModel;
  List<String> _openAiModels = [];

  /// Penyedia AI yang sedang dipilih (dipakai pilah + terjemah).
  AiProvider get _currentProvider {
    if (_provider == 'openai') {
      return AiProvider.openAi(
        apiKey: _openAiKey,
        model: _openAiModel,
        baseUrl: _openAiBaseUrl,
      );
    }
    return AiProvider.gemini(apiKey: _apiKey, model: _model);
  }

  List<DetectedItem> get _draftItems =>
      _items.where((item) => _dialogIds.contains(item.id)).toList();

  int get _translatedCount => _translations.length;

  @override
  void initState() {
    super.initState();
    _loadApiKey();
    _loadModel();
    _loadProviderSettings();
  }

  Future<void> _loadProviderSettings() async {
    final prefs = await SharedPreferences.getInstance();
    final provider = prefs.getString(_providerPref) ?? 'gemini';
    final preset =
        prefs.getString(_openAiPresetPref) ??
        AiProvider.openAiPresets.first.label;
    final baseUrl =
        prefs.getString(_openAiBaseUrlPref) ??
        AiProvider.openAiPresets.first.baseUrl;
    final key = prefs.getString(_openAiKeyPref) ?? '';
    final model =
        prefs.getString(_openAiModelPref) ??
        AiProvider.openAiPresets.first.exampleModel;
    if (!mounted) return;
    setState(() {
      _provider = provider;
      _openAiPreset = preset;
      _openAiBaseUrl = baseUrl;
      _openAiKey = key;
      _openAiModel = model;
      _openAiBaseUrlController.text = baseUrl;
      _openAiKeyController.text = key;
      _openAiModelController.text = model;
    });
  }

  Future<void> _saveProvider(String provider) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_providerPref, provider);
    if (!mounted) return;
    setState(() {
      _provider = provider;
      _error = null;
      _status = provider == 'openai'
          ? 'Penyedia AI: AI lain (OpenAI-compatible). Isi key dan modelnya di bawah.'
          : 'Penyedia AI: Gemini.';
    });
  }

  Future<void> _saveOpenAiPreset(String presetLabel) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_openAiPresetPref, presetLabel);
    final preset = AiProvider.openAiPresets
        .where((p) => p.label == presetLabel)
        .firstOrNull;
    if (!mounted) return;
    setState(() {
      _openAiPreset = presetLabel;
      if (preset != null) {
        _openAiBaseUrl = preset.baseUrl;
        _openAiModel = preset.exampleModel;
        _openAiBaseUrlController.text = preset.baseUrl;
        _openAiModelController.text = preset.exampleModel;
        prefs.setString(_openAiBaseUrlPref, preset.baseUrl);
        prefs.setString(_openAiModelPref, preset.exampleModel);
      }
      _openAiModels = [];
    });
  }

  Future<void> _saveOpenAiBaseUrl(String value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_openAiBaseUrlPref, value.trim());
    if (!mounted) return;
    setState(() => _openAiBaseUrl = value.trim());
  }

  Future<void> _saveOpenAiKey(String value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_openAiKeyPref, value.trim());
    if (!mounted) return;
    setState(() => _openAiKey = value.trim());
  }

  Future<void> _saveOpenAiModel(String value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_openAiModelPref, value.trim());
    if (!mounted) return;
    setState(() {
      _openAiModel = value.trim();
      _openAiModelController.text = value.trim();
    });
  }

  Future<void> _loadModel() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_modelPref) ?? AiModels.defaultModel;
    if (!mounted) return;
    setState(() {
      _model = saved;
      if (!_availableModels.contains(_model)) {
        _availableModels = [..._availableModels, _model];
      }
    });
  }

  Future<void> _saveModel(String model) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_modelPref, model);
    if (!mounted) return;
    setState(() {
      _model = model;
      if (!_availableModels.contains(model)) {
        _availableModels = [..._availableModels, model];
      }
      _status = 'Model Gemini: $model (dipakai buat pilah + terjemah).';
    });
  }

  /// Muat daftar model yang bisa dipakai key ini dari penyedia yang
  /// sedang dipilih (Google untuk Gemini, GET /models untuk AI lain).
  Future<void> _loadModelsFromApi() async {
    if (_provider == 'openai') {
      if (_openAiKey.trim().isEmpty) {
        setState(
          () => _error = 'Isi API key AI lain dulu, baru muat daftar model.',
        );
        return;
      }
    } else if (_apiKey.trim().isEmpty) {
      setState(() => _error = 'Isi API key Gemini dulu, baru muat daftar model.');
      return;
    }
    setState(() {
      _loadingModels = true;
      _error = null;
    });
    try {
      final models = _provider == 'openai'
          ? await AiModels.fetchOpenAiModels(
              baseUrl: _openAiBaseUrl,
              apiKey: _openAiKey,
            )
          : await AiModels.fetchAvailable(apiKey: _apiKey);
      if (!mounted) return;
      setState(() {
        if (_provider == 'openai') {
          _openAiModels = models;
          _status = models.isEmpty
              ? 'Server tidak mengembalikan daftar model.'
              : '${models.length} model dimuat dari server AI.';
        } else {
          _availableModels = models.isEmpty ? AiModels.presetModels : models;
          if (!_availableModels.contains(_model)) {
            _availableModels = [..._availableModels, _model];
          }
          _status = '${_availableModels.length} model dimuat dari Google.';
        }
      });
    } on AiModelsError catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loadingModels = false);
    }
  }

  /// Pakai nama model yang diketik manual (model apa saja).
  void _useCustomModel() {
    final custom = _modelController.text.trim();
    if (custom.isEmpty) return;
    _modelController.clear();
    _saveModel(custom);
  }

  Future<void> _loadApiKey() async {
    final prefs = await SharedPreferences.getInstance();
    final key = prefs.getString(_apiKeyPref) ?? '';
    if (!mounted) return;
    setState(() {
      _apiKey = key;
      _keyController.text = key;
    });
  }

  Future<void> _saveApiKey() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_apiKeyPref, _keyController.text.trim());
    if (!mounted) return;
    setState(() {
      _apiKey = _keyController.text.trim();
      _status = 'API key Gemini disimpan di HP ini.';
    });
  }

  @override
  void dispose() {
    _keyController.dispose();
    _modelController.dispose();
    _openAiBaseUrlController.dispose();
    _openAiKeyController.dispose();
    _openAiModelController.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------- Langkah 1

  Future<void> _pickFile() async {
    setState(() {
      _error = null;
      _status = '';
    });
    final files = await FilePickerPlatform.instance.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['xml', 'json', 'txt', 'csv', 'zip'],
    );
    if (files.isEmpty) return;
    final picked = files.single;
    final name = picked.name;
    late final Uint8List bytes;
    try {
      bytes = await picked.readAsBytes();
    } catch (_) {
      setState(() => _error = 'Tidak bisa membaca file $name.');
      return;
    }
    setState(() => _status = 'Memindai $name ...');
    try {
      if (name.toLowerCase().endsWith('.zip')) {
        final extracted = ZipService.extract(bytes);
        final textFiles = ZipService.textFiles(extracted);
        final scan = Detector.scanFiles(textFiles);
        setState(() {
          _inputName = name;
          _isZip = true;
          _zipFiles = extracted;
          _textFiles = textFiles;
          _items = scan.items;
          _dialogIds = scan.items.map((item) => item.id).toSet();
          _sorted = false;
          _translations = {};
          _lastImport = null;
          _step = 1;
          _status =
              'Terdeteksi ${scan.items.length} kandidat teks dari ${scan.files.length} file.';
        });
      } else {
        final text = utf8.decode(bytes);
        final scan = Detector.scanFiles({name: text});
        setState(() {
          _inputName = name;
          _isZip = false;
          _zipFiles = null;
          _textFiles = {name: text};
          _items = scan.items;
          _dialogIds = scan.items.map((item) => item.id).toSet();
          _sorted = false;
          _translations = {};
          _lastImport = null;
          _step = 1;
          _status = 'Terdeteksi ${scan.items.length} kandidat teks.';
        });
      }
    } catch (e) {
      setState(() {
        _error = 'Gagal memindai file: $e';
        _status = '';
      });
    }
  }

  // ---------------------------------------------------------- Langkah 2

  Future<void> _sortWithAi() async {
    if (_items.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
      _progress = 0;
      _status = 'Memilah dengan ${_currentProvider.label} ...';
    });
    try {
      final hint = _items.any((item) => item.kind == 'rpgmaker')
          ? 'RPG Maker (event, kode 401 dialog, 102 pilihan)'
          : null;
      final result = await AiSortService.sortItems(
        provider: _currentProvider,
        items: _items,
        gameHint: hint,
        onProgress: (done, total) {
          if (mounted) setState(() => _progress = done / total);
        },
      );
      setState(() {
        _dialogIds = result.dialogIds.toSet();
        _sorted = true;
        _busy = false;
        _status =
            'AI selesai memilah: ${result.dialogIds.length} dialog, '
            '${result.nonDialogIds.length} bukan dialog. '
            'Centang/uncentang kalau ada yang salah, lalu lanjut jadi draft.';
      });
    } on AiSortError catch (e) {
      setState(() {
        _busy = false;
        _error = e.message;
        _status = '';
      });
    }
  }

  // ---------------------------------------------------------- Langkah 3

  Future<void> _saveTextFile(String outName, String content) async {
    setState(() {
      _error = null;
      _status = 'Menyiapkan $outName ...';
    });
    try {
      final uri = await FilePickerPlatform.instance.saveFile(
        dialogTitle: 'Simpan $outName',
        fileName: outName,
        bytes: Uint8List.fromList(utf8.encode(content)),
        mimeType: _mimeTypeFor(outName),
      );
      if (uri != null) {
        setState(() => _status = 'Tersimpan: $outName');
      } else {
        final dir = await getTemporaryDirectory();
        final tmp = File('${dir.path}/$outName');
        await tmp.writeAsBytes(utf8.encode(content));
        await SharePlus.instance.share(
          ShareParams(files: [XFile(tmp.path)], text: outName),
        );
        setState(() => _status = 'Dibagikan lewat share sheet.');
      }
    } catch (e) {
      setState(() {
        _error = 'Gagal menyimpan: $e';
        _status = '';
      });
    }
  }

  String _stem() {
    if (_isZip || _inputName == null) return 'game';
    final parts = _inputName!.split('.');
    return parts.length > 1
        ? parts.sublist(0, parts.length - 1).join('.')
        : _inputName!;
  }

  Future<void> _exportDraft({required bool json}) async {
    final draft = _draftItems;
    if (draft.isEmpty) {
      setState(() => _error = 'Draft kosong. Pilih dulu dialognya.');
      return;
    }
    final source = _inputName ?? 'game';
    final content = json
        ? AiExchange.exportJson(source, draft)
        : AiExchange.exportTxt(source, draft);
    final ext = json ? 'json' : 'txt';
    await _saveTextFile('${_stem()}-draft.$ext', content);
    setState(() {
      _status =
          '${draft.length} dialog diexport ke ${_stem()}-draft.$ext. '
          'Kirim file ini ke AI untuk diterjemahkan, jangan ubah nomor dan kode seperti \\C[14].';
    });
  }

  Future<void> _importAi() async {
    if (_draftItems.isEmpty) return;
    final files = await FilePickerPlatform.instance.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['json', 'txt'],
    );
    if (files.isEmpty) return;
    final picked = files.single;
    late final String text;
    try {
      text = utf8.decode(await picked.readAsBytes());
    } catch (_) {
      setState(() => _error = 'Tidak bisa membaca file ${picked.name}.');
      return;
    }
    Map<int, String> translations;
    try {
      translations = AiExchange.parseAny(text);
    } on FormatException catch (e) {
      // Validasi gagal -> tidak ada yang diterapkan.
      setState(() {
        _error = 'Import gagal: ${e.message} Tidak ada yang diubah.';
        _status = '';
      });
      return;
    }
    final applied = AiExchange.applyTranslations(_draftItems, translations);
    setState(() {
      _translations = {
        ..._translations,
        ...applied.appliedTranslations,
      };
      _lastImport = applied.result;
      final result = applied.result;
      _status =
          'Import: ${result.applied} diterapkan, '
          '${result.skippedEmpty.length} kosong (tidak ditimpa), '
          '${result.missingIds.length} belum ada terjemahan, '
          '${result.unknownIds.length} ID tidak dikenal.'
          '${result.codeWarnings.isNotEmpty ? ' Peringatan: ${result.codeWarnings.length} terjemahan kehilangan kode/placeholder.' : ''}';
    });
  }

  Future<void> _translateWithAi() async {
    final draft = _draftItems;
    if (draft.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
      _progress = 0;
      _status = 'Menerjemahkan dengan ${_currentProvider.label} ...';
    });
    try {
      final all = <int, String>{};
      const batchSize = 50;
      for (var start = 0; start < draft.length; start += batchSize) {
        final end = (start + batchSize).clamp(0, draft.length);
        final batch = draft.sublist(start, end);
        final translated = await Translator.translateBatch(
          provider: _currentProvider,
          items: batch,
        );
        all.addAll(translated);
        if (mounted) setState(() => _progress = end / draft.length);
      }
      setState(() {
        _translations = {..._translations, ...all};
        _busy = false;
        _status = 'Selesai: ${all.length} dari ${draft.length} dialog diterjemahkan via ${_currentProvider.label}.';
      });
    } on TranslatorError catch (e) {
      setState(() {
        _busy = false;
        _error = e.message;
        _status = '';
      });
    }
  }

  // ---------------------------------------------------------- Langkah 4

  Future<void> _exportResult() async {
    if (_inputName == null || _textFiles == null) return;
    if (_translations.isEmpty) {
      setState(() => _error = 'Belum ada terjemahan. Import / terjemah dulu di Langkah 3.');
      return;
    }
    setState(() {
      _error = null;
      _status = 'Menyiapkan file hasil ...';
    });
    try {
      late List<int> outBytes;
      late String outName;
      if (_isZip && _zipFiles != null) {
        final newTexts = Exporter.applyToFiles(
          _textFiles!,
          _items,
          _translations,
        );
        final merged = Map<String, List<int>>.from(_zipFiles!);
        for (final entry in newTexts.entries) {
          merged[entry.key] = utf8.encode(entry.value);
        }
        outBytes = ZipService.create(merged);
        outName = '${_stem()}-ID.zip';
      } else {
        final newText = Exporter.applyToText(
          _inputName!,
          _textFiles![_inputName]!,
          _items,
          _translations,
        );
        outBytes = utf8.encode(newText);
        final parts = _inputName!.split('.');
        final ext = parts.length > 1 ? parts.last : 'txt';
        final stem = parts.length > 1
            ? parts.sublist(0, parts.length - 1).join('.')
            : _inputName!;
        outName = '$stem-ID.$ext';
      }
      final uri = await FilePickerPlatform.instance.saveFile(
        dialogTitle: 'Simpan hasil terjemahan',
        fileName: outName,
        bytes: Uint8List.fromList(outBytes),
        mimeType: _mimeTypeFor(outName),
      );
      if (uri != null) {
        setState(
          () => _status =
              'Tersimpan: $outName (${_translations.length} terjemahan diterapkan, struktur file sama).',
        );
      } else {
        final dir = await getTemporaryDirectory();
        final tmp = File('${dir.path}/$outName');
        await tmp.writeAsBytes(outBytes);
        await SharePlus.instance.share(
          ShareParams(files: [XFile(tmp.path)], text: outName),
        );
        setState(() => _status = 'Dibagikan lewat share sheet.');
      }
    } catch (e) {
      setState(() {
        _error = 'Gagal export: $e';
        _status = '';
      });
    }
  }

  // ------------------------------------------------------------------ UI

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Dialog Extractor')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _stepHeader(),
            const SizedBox(height: 12),
            if (_error != null)
              Card(
                color: Colors.red.shade50,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(_error!, style: const TextStyle(color: Colors.red)),
                ),
              ),
            if (_status.isNotEmpty)
              Card(
                color: Colors.teal.shade50,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(_status),
                ),
              ),
            if (_busy) LinearProgressIndicator(value: _progress),
            const SizedBox(height: 12),
            if (_step == 0) _stepPickFile(),
            if (_step == 1) _stepSort(),
            if (_step == 2) _stepDraft(),
            if (_step == 3) _stepExport(),
          ],
        ),
      ),
    );
  }

  Widget _stepHeader() {
    const labels = [
      '1. Pilih file',
      '2. Pilah dengan AI',
      '3. Draft & Terjemah',
      '4. Export hasil',
    ];
    return Row(
      children: [
        for (var i = 0; i < labels.length; i++)
          Expanded(
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 2),
              padding: const EdgeInsets.symmetric(vertical: 6),
              decoration: BoxDecoration(
                color: i == _step ? Colors.teal : Colors.grey.shade300,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                labels[i],
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11,
                  color: i == _step ? Colors.white : Colors.black87,
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _stepPickFile() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Langkah 1 — Pilih file game',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            const Text(
              'Pilih file XML, JSON, TXT, CSV, atau ZIP berisi file-file itu. '
              'APK memindai isinya dan mendeteksi kandidat dialog.',
            ),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: _pickFile,
              child: const Text('Pilih file game'),
            ),
          ],
        ),
      ),
    );
  }

  /// Pengaturan untuk penyedia Gemini (key + pilihan model).
  List<Widget> _geminiSettings() {
    return [
      TextField(
        controller: _keyController,
        obscureText: true,
        decoration: const InputDecoration(
          labelText: 'API key Gemini (gratis, Google AI Studio)',
          border: OutlineInputBorder(),
        ),
      ),
      const SizedBox(height: 8),
      Row(
        children: [
          ElevatedButton(
            onPressed: _saveApiKey,
            child: const Text('Simpan key'),
          ),
        ],
      ),
      const SizedBox(height: 12),
      Row(
        children: [
          Expanded(
            child: DropdownButtonFormField<String>(
              // `value` deprecated di Flutter ini; pakai initialValue
              // + ValueKey supaya field ikut ke-reset tiap model berubah.
              key: ValueKey(_model),
              initialValue: _model,
              decoration: const InputDecoration(
                labelText: 'Model Gemini',
                border: OutlineInputBorder(),
              ),
              items: [
                for (final m in _availableModels)
                  DropdownMenuItem(value: m, child: Text(m)),
              ],
              onChanged: (value) {
                if (value != null) _saveModel(value);
              },
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            tooltip: 'Muat daftar model dari Google',
            onPressed: _loadingModels ? null : _loadModelsFromApi,
            icon: _loadingModels
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh),
          ),
        ],
      ),
      const SizedBox(height: 8),
      Row(
        children: [
          Expanded(
            child: TextField(
              controller: _modelController,
              decoration: const InputDecoration(
                labelText: 'Model lain (ketik nama model apa saja)',
                border: OutlineInputBorder(),
              ),
            ),
          ),
          const SizedBox(width: 8),
          ElevatedButton(
            onPressed: _useCustomModel,
            child: const Text('Pakai'),
          ),
        ],
      ),
      const SizedBox(height: 8),
      const Text(
        'Model yang sama dipakai juga buat terjemah di Langkah 3. '
        'Kalau satu model error 404 (dipensiunkan Google), ganti ke '
        'model lain di sini atau ketik nama model baru.',
        style: TextStyle(color: Colors.grey),
      ),
    ];
  }

  /// Pengaturan untuk AI lain (endpoint OpenAI-compatible).
  List<Widget> _openAiSettings() {
    final preset = AiProvider.openAiPresets
        .where((p) => p.label == _openAiPreset)
        .firstOrNull;
    return [
      DropdownButtonFormField<String>(
        key: ValueKey(_openAiPreset),
        initialValue: _openAiPreset,
        decoration: const InputDecoration(
          labelText: 'Layanan AI',
          border: OutlineInputBorder(),
        ),
        items: [
          for (final p in AiProvider.openAiPresets)
            DropdownMenuItem(value: p.label, child: Text(p.label)),
          const DropdownMenuItem(
            value: 'Lainnya',
            child: Text('Lainnya (isi alamat sendiri)'),
          ),
        ],
        onChanged: (value) {
          if (value != null) _saveOpenAiPreset(value);
        },
      ),
      const SizedBox(height: 8),
      TextField(
        controller: _openAiBaseUrlController,
        decoration: const InputDecoration(
          labelText: 'Alamat server (contoh: https://api.groq.com/openai/v1)',
          border: OutlineInputBorder(),
        ),
        onChanged: _saveOpenAiBaseUrl,
      ),
      const SizedBox(height: 8),
      TextField(
        controller: _openAiKeyController,
        obscureText: true,
        decoration: const InputDecoration(
          labelText: 'API key',
          border: OutlineInputBorder(),
        ),
        onChanged: _saveOpenAiKey,
      ),
      const SizedBox(height: 8),
      TextField(
        controller: _openAiModelController,
        decoration: const InputDecoration(
          labelText: 'Model (contoh: llama-3.3-70b-versatile)',
          border: OutlineInputBorder(),
        ),
        onChanged: _saveOpenAiModel,
      ),
      if (_openAiModels.isNotEmpty) ...[
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          key: ValueKey(_openAiModel),
          initialValue: _openAiModels.contains(_openAiModel)
              ? _openAiModel
              : null,
          decoration: const InputDecoration(
            labelText: 'Pilih dari daftar model server',
            border: OutlineInputBorder(),
          ),
          items: [
            for (final m in _openAiModels)
              DropdownMenuItem(value: m, child: Text(m)),
          ],
          onChanged: (value) {
            if (value != null) _saveOpenAiModel(value);
          },
        ),
      ],
      const SizedBox(height: 8),
      Row(
        children: [
          ElevatedButton(
            onPressed: _loadingModels ? null : _loadModelsFromApi,
            child: const Text('Muat daftar model'),
          ),
        ],
      ),
      const SizedBox(height: 8),
      Text(
        preset == null
            ? 'Isi alamat server, key, dan nama model layanan AI lain yang menyediakan endpoint OpenAI-compatible.'
            : '${preset.keyHint}. Model dan key yang sama dipakai juga buat terjemah di Langkah 3.',
        style: const TextStyle(color: Colors.grey),
      ),
    ];
  }

  Widget _stepSort() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Langkah 2 — Pilah dengan AI',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(
              'Terdeteksi ${_items.length} kandidat teks'
              '${_sorted ? ' — AI memilah ${_dialogIds.length} dialog.' : ' — belum dipilah.'}',
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              key: ValueKey(_provider),
              initialValue: _provider,
              decoration: const InputDecoration(
                labelText: 'Penyedia AI',
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(
                  value: 'gemini',
                  child: Text('Gemini (Google AI Studio, gratis)'),
                ),
                DropdownMenuItem(
                  value: 'openai',
                  child: Text('AI lain (Groq, OpenRouter, DeepSeek, ChatGPT...)'),
                ),
              ],
              onChanged: (value) {
                if (value != null) _saveProvider(value);
              },
            ),
            const SizedBox(height: 12),
            if (_provider == 'gemini') ..._geminiSettings(),
            if (_provider == 'openai') ..._openAiSettings(),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: _busy ? null : _sortWithAi,
              child: const Text('Pilah dengan AI'),
            ),
            const SizedBox(height: 8),
            const Text(
              'Tanpa key juga bisa lanjut: centang manual di bawah, '
              'lalu export draft di Langkah 3.',
              style: TextStyle(color: Colors.grey),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 300,
              child: ListView.builder(
                itemCount: _items.length,
                itemBuilder: (context, index) {
                  final item = _items[index];
                  final isDialog = _dialogIds.contains(item.id);
                  return CheckboxListTile(
                    title: Text(
                      item.text,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text('${item.file} · #${item.id}'),
                    value: isDialog,
                    onChanged: (value) {
                      setState(() {
                        if (value == true) {
                          _dialogIds.add(item.id);
                        } else {
                          _dialogIds.remove(item.id);
                        }
                      });
                    },
                  );
                },
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                TextButton(
                  onPressed: () => setState(() => _step = 0),
                  child: const Text('Kembali'),
                ),
                const Spacer(),
                ElevatedButton(
                  onPressed: _dialogIds.isEmpty
                      ? null
                      : () => setState(() => _step = 2),
                  child: Text('Lanjut jadi draft (${_dialogIds.length})'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _stepDraft() {
    final draft = _draftItems;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Langkah 3 — Draft & Terjemah',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(
              'Draft: ${draft.length} dialog · '
              'Diterjemahkan: $_translatedCount',
            ),
            if (_lastImport != null)
              Text(
                'Import terakhir: ${_lastImport!.applied} diterapkan, '
                '${_lastImport!.skippedEmpty.length} kosong, '
                '${_lastImport!.missingIds.length} hilang.',
              ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ElevatedButton(
                  onPressed: () => _exportDraft(json: true),
                  child: const Text('Export buat AI (JSON)'),
                ),
                ElevatedButton(
                  onPressed: () => _exportDraft(json: false),
                  child: const Text('Export buat AI (TXT)'),
                ),
                ElevatedButton(
                  onPressed: _importAi,
                  child: const Text('Import hasil AI'),
                ),
                ElevatedButton(
                  onPressed: _busy ? null : _translateWithAi,
                  child: const Text('Terjemah via Gemini'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 300,
              child: ListView.builder(
                itemCount: draft.length,
                itemBuilder: (context, index) {
                  final item = draft[index];
                  final translated = _translations[item.id];
                  return ListTile(
                    title: Text(
                      item.text,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      translated ?? '— belum diterjemahkan —',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    leading: Text('#${item.id}'),
                  );
                },
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                TextButton(
                  onPressed: () => setState(() => _step = 1),
                  child: const Text('Kembali'),
                ),
                const Spacer(),
                ElevatedButton(
                  onPressed: _translations.isEmpty
                      ? null
                      : () => setState(() => _step = 3),
                  child: const Text('Lanjut ke Export'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _stepExport() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Langkah 4 — Export hasil',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(
              '$_translatedCount terjemahan akan dipasang ke lokasi asalnya '
              'di ${_inputName ?? 'file game'}, mengganti bahasa lama. '
              'Struktur file/ZIP dipertahankan.',
            ),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: _exportResult,
              child: const Text('Export Hasil'),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () => setState(() => _step = 2),
              child: const Text('Kembali ke Draft'),
            ),
            TextButton(
              onPressed: () => setState(() {
                _step = 0;
                _items = [];
                _dialogIds = {};
                _translations = {};
                _inputName = null;
              }),
              child: const Text('Mulai file baru'),
            ),
          ],
        ),
      ),
    );
  }
}
