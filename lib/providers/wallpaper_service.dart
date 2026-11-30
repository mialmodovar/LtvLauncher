/*
 * FLauncher
 * Copyright (C) 2021  Étienne Fesser
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program.  If not, see <https://www.gnu.org/licenses/>.
 */

import 'dart:io';
import 'dart:async';
import 'dart:ui' as ui;
import 'dart:ui' show PlatformDispatcher;

import 'package:flauncher/flauncher_channel.dart';
import 'package:flauncher/gradients.dart';
import 'package:flauncher/providers/settings_service.dart';
import 'package:flutter/cupertino.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

class WallpaperService extends ChangeNotifier {
  final FLauncherChannel _fLauncherChannel;
  final SettingsService _settingsService;

  late File _wallpaperFile;
  late File _wallpaperDayFile;
  late File _wallpaperNightFile;
  Timer? _timer;

  ImageProvider? _wallpaper;
  String? _wallpaperPath;
  bool? _lastIsDay;
  int _version = 0;
  int _updateWallpaperCallCount = 0;

  // Liquid Glass theme: a small, already blurred copy of the background. It is
  // made once per wallpaper change and only while that theme is selected.
  ui.Image? _glassImage;
  String? _glassSourceKey;
  bool _lastGlassEnabled = false;
  int _updateGlassCallCount = 0;

  ImageProvider?  get wallpaper     => _wallpaper;
  int             get version       => _version;
  ui.Image?       get glassImage    => _glassImage;

  FLauncherGradient get gradient => FLauncherGradients.all.firstWhere(
        (gradient) => gradient.uuid == _settingsService.gradientUuid,
        orElse: () => FLauncherGradients.pitchBlack,
      );

  WallpaperService(this._fLauncherChannel, this._settingsService) :
    _wallpaper = null
  {
    _settingsService.addListener(_onSettingsChanged);
    _init();
  }

  bool _lastTimeBasedEnabled = false;

  // A quarter of the screen: frostImage halves it once more before blurring.
  static const int _glassImageWidth = 480;
  static const double _glassBlurSigmaPerSpread = 2.6;

  void _onSettingsChanged() {
    final glassEnabled = _settingsService.themes == 'glass';
    if (glassEnabled != _lastGlassEnabled) {
      _lastGlassEnabled = glassEnabled;
      _updateGlass();
    }
    final enabled = _settingsService.timeBasedWallpaperEnabled;
    if (enabled != _lastTimeBasedEnabled) {
      _lastTimeBasedEnabled = enabled;
      _updateTimerState();
      _updateWallpaper();
    }
  }

  @override
  void dispose() {
    _settingsService.removeListener(_onSettingsChanged);
    _timer?.cancel();
    _glassImage?.dispose();
    _glassImage = null;
    super.dispose();
  }

  Future<void> _init() async {
    final directory = await getApplicationDocumentsDirectory();
    _wallpaperFile = File("${directory.path}/wallpaper");
    _wallpaperDayFile = File("${directory.path}/wallpaper_day");
    _wallpaperNightFile = File("${directory.path}/wallpaper_night");

    _lastTimeBasedEnabled = _settingsService.timeBasedWallpaperEnabled;
    _lastGlassEnabled = _settingsService.themes == 'glass';
    await _updateWallpaper();
    _updateTimerState();
  }

  void _updateTimerState() {
    final enabled = _settingsService.timeBasedWallpaperEnabled;
    if (enabled && (_timer == null || !_timer!.isActive)) {
      _timer = Timer.periodic(const Duration(minutes: 1), (_) => _onTick());
    } else if (!enabled && _timer != null) {
      _timer?.cancel();
      _timer = null;
    }
  }

  static bool _isDayNow() {
    final hour = DateTime.now().hour;
    return hour >= 6 && hour < 18;
  }

  // The minute tick only touches the file system when day/night flips.
  void _onTick() {
    if (_isDayNow() != _lastIsDay) {
      _updateWallpaper();
    }
  }

  // Decode at screen width instead of the photo's full resolution (a 12MP
  // photo is ~48 MB decoded). Height follows the aspect ratio, which keeps
  // BoxFit.cover sharp for any image not wider than the screen.
  static ImageProvider _sizedImage(File file) {
    final views = PlatformDispatcher.instance.views;
    final width = views.isEmpty ? 0 : views.first.physicalSize.width.round();
    final image = FileImage(file);
    return width > 0 ? ResizeImage(image, width: width) : image;
  }

  Future<void> _updateWallpaper({bool force = false}) async {
    final callId = ++_updateWallpaperCallCount;
    final isDay = _isDayNow();
    final enabled = _settingsService.timeBasedWallpaperEnabled;

    File? newFile;

    if (enabled) {
      if (isDay && await _wallpaperDayFile.exists()) {
        newFile = _wallpaperDayFile;
      } else if (!isDay && await _wallpaperNightFile.exists()) {
        newFile = _wallpaperNightFile;
      } else if (await _wallpaperFile.exists()) {
        newFile = _wallpaperFile; // Fallback
      }
    } else {
      if (await _wallpaperFile.exists()) {
        newFile = _wallpaperFile;
      }
    }

    if (callId == _updateWallpaperCallCount) {
      _lastIsDay = isDay;
      if (_wallpaperPath != newFile?.path || force) {
        _wallpaperPath = newFile?.path;
        _wallpaper = newFile == null ? null : _sizedImage(newFile);
        notifyListeners();
        _updateGlass(force: true);
      }
    }
  }

  // Builds the backdrop sampled by the Liquid Glass surfaces: the wallpaper
  // decoded at ~1/8 of the screen width and blurred once, or a tiny raster of
  // the gradient (already smooth, no blur needed).
  Future<void> _updateGlass({bool force = false}) async {
    final callId = ++_updateGlassCallCount;
    ui.Image? image;
    String? key;

    if (_lastGlassEnabled) {
      try {
        final path = _wallpaperPath;
        key = path ?? 'gradient:${_settingsService.gradientUuid}';
        if (!force && key == _glassSourceKey && _glassImage != null) {
          return;
        }
        image = path == null ? await _rasterizeGradient() : await _blurWallpaper(File(path));
      } catch (e) {
        debugPrint('WallpaperService: glass backdrop failed: $e');
        image = null;
        key = null;
      }
    }

    if (callId != _updateGlassCallCount) {
      image?.dispose();
      return;
    }

    final old = _glassImage;
    _glassImage = image;
    _glassSourceKey = key;
    if (old == null && image == null) return;
    notifyListeners();
    if (old != null) {
      // The old image may still be in the frame being built; release it afterwards.
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
  }

  Future<ui.Image> _blurWallpaper(File file) async {
    final bytes = await file.readAsBytes();
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: _glassImageWidth);
    final frame = await codec.getNextFrame();
    codec.dispose();
    final source = frame.image;
    final blurred = await frostImage(source);
    source.dispose();
    return blurred;
  }

  /// Frosts a small image like the Stremio Origin glass: halves it (1/4 -> 1/8 of the
  /// screen) when it is still wider than 300 px, then runs four gaussian passes of
  /// widening spread (1.0, 1.4, 1.8, 2.6), so shapes end up as pure colour washes.
  /// Cheap because it runs once on a tiny image. Does not dispose [source].
  static Future<ui.Image> frostImage(ui.Image source) async {
    ui.Image current = source;
    if (source.width > 300) {
      final width = (source.width + 1) ~/ 2;
      final height = (source.height + 1) ~/ 2;
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawImageRect(
        source,
        Rect.fromLTWH(0, 0, source.width.toDouble(), source.height.toDouble()),
        Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
        Paint()..filterQuality = FilterQuality.medium,
      );
      final picture = recorder.endRecording();
      current = await picture.toImage(width, height);
      picture.dispose();
    }

    final width = current.width;
    final height = current.height;
    final bounds = Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
    for (final spread in const [1.0, 1.4, 1.8, 2.6]) {
      final sigma = spread * _glassBlurSigmaPerSpread;
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.saveLayer(
        bounds,
        Paint()..imageFilter = ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.clamp),
      );
      canvas.drawImage(current, Offset.zero, Paint()..filterQuality = FilterQuality.low);
      canvas.restore();
      final picture = recorder.endRecording();
      final next = await picture.toImage(width, height);
      picture.dispose();
      if (!identical(current, source)) current.dispose();
      current = next;
    }
    return current;
  }

  Future<ui.Image> _rasterizeGradient() async {
    final views = PlatformDispatcher.instance.views;
    final screen = views.isEmpty ? const Size(16, 9) : views.first.physicalSize;
    final aspect = screen.isEmpty ? 16 / 9 : screen.width / screen.height;
    const width = 96;
    final height = (width / aspect).round().clamp(1, 4096);
    final rect = Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());

    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawRect(rect, Paint()..shader = gradient.gradient.createShader(rect));
    final picture = recorder.endRecording();
    final image = await picture.toImage(width, height);
    picture.dispose();
    return image;
  }

  Future<void> pickWallpaper() async {
    await _pickAndSave(_wallpaperFile);
  }

  Future<void> pickWallpaperDay() async {
    await _pickAndSave(_wallpaperDayFile);
  }

  Future<void> pickWallpaperNight() async {
    await _pickAndSave(_wallpaperNightFile);
  }

  Future<void> _pickAndSave(File targetFile) async {
    if (!await _fLauncherChannel.checkForGetContentAvailability()) {
      throw NoFileExplorerException();
    }

    final imagePicker = ImagePicker();
    final pickedFile = await imagePicker.pickImage(source: ImageSource.gallery);
    if (pickedFile != null) {
      // Use stream for memory efficiency
      final readStream = pickedFile.openRead();
      final writeStream = targetFile.openWrite();
      await readStream.cast<List<int>>().pipe(writeStream);

      // Evict from cache to ensure UI updates
      await FileImage(targetFile).evict();
      await _sizedImage(targetFile).evict();

      _version++;
      await _updateWallpaper(force: true);
    }
  }

  Future<void> setGradient(FLauncherGradient fLauncherGradient) async {
    if (await _wallpaperFile.exists()) {
      await _wallpaperFile.delete();
    }

    await _settingsService.setGradientUuid(fLauncherGradient.uuid);
    // Drop the stale wallpaper image so the gradient shows without a restart.
    await _updateWallpaper(force: true);
  }
}

class NoFileExplorerException implements Exception {}
