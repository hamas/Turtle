import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:background_downloader/background_downloader.dart';
import 'package:dart_dlp/dart_dlp.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:turtle/features/downloader/domain/models/media_info.dart';
import 'package:turtle/features/downloader/presentation/providers/download_provider.dart';
import 'package:turtle/features/settings/presentation/providers/settings_state.dart';
import 'package:connectivity_plus/connectivity_plus.dart';

final downloadServiceProvider = Provider<DownloadService>((ref) {
  final service = DownloadService(
    ref.read(downloadTasksProvider.notifier),
    ref,
  );
  // ref.onDispose(() => service.dispose()); // DlpController lifecycle managed per task usually, or we can keep engine
  return service;
});

class DownloadService {
  final DownloadNotifier _notifier;
  final Ref _ref;
  final DlpEngine _engine = DlpEngine();

  DownloadService(this._notifier, this._ref) {
    _engine.registerExtractor(YouTubeExtractor());
  }

  Future<MediaInfo> getMediaInfo(String url) async {
    try {
      final videoData = await _engine.extract(url);
      return _mapToMediaInfo(videoData);
    } catch (e) {
      debugPrint('DownloadService: Extract Error $e');
      throw Exception('Could not extract media info: $e');
    }
  }

  MediaInfo _mapToMediaInfo(VideoData data) {
    // Map dart_dlp streams to app's MediaInfo models
    final muxed = <VideoStreamInfo>[];
    final videoOnly = <VideoStreamInfo>[];
    final audioOnly = <AudioStreamInfo>[];

    // Helper to map
    // (Previous loop removed as it was unused)

    // Map Video Only
    for (var s in data.videoOnlyStreams) {
      videoOnly.add(
        VideoStreamInfo(
          id: s.url.hashCode.toString(),
          url: s.url,
          qualityLabel: s.quality ?? 'HD',
          codec: s.format,
          container: 'mp4',
          size: 0,
          bitrateMbps: 0.0,
        ),
      );
    }

    // Map Audio Only
    for (var s in data.audioOnlyStreams) {
      audioOnly.add(
        AudioStreamInfo(
          id: s.url.hashCode.toString(),
          url: s.url,
          bitrateKbps: 128,
          codec: s.format,
          container: 'm4a',
          size: 0,
        ),
      );
    }

    // Map Muxed (data.streams usually contains muxed or all)
    // We'll assume data.streams contains muxed ones.
    for (var s in data.streams) {
      muxed.add(
        VideoStreamInfo(
          id: s.url.hashCode.toString(),
          url: s.url,
          qualityLabel: s.quality ?? 'SD',
          codec: s.format,
          container: 'mp4',
          size: 0,
          bitrateMbps: 0.0,
        ),
      );
    }

    return MediaInfo(
      title: data.title,
      author: data.metadata['uploader'] as String? ?? 'Unknown',
      thumbnailUrl: data.metadata['thumbnail'] as String? ?? '',
      duration: data.metadata['duration'] is int
          ? Duration(seconds: data.metadata['duration'] as int)
          : _parseDuration(data.metadata['duration'] as String? ?? '0:00'),
      videoId: data.id,
      muxedStreams: muxed,
      videoOnlyStreams: videoOnly,
      audioOnlyStreams: audioOnly,
    );
  }

  Duration _parseDuration(String s) {
    try {
      final parts = s.split(':').map(int.parse).toList();
      if (parts.length == 3) {
        return Duration(hours: parts[0], minutes: parts[1], seconds: parts[2]);
      }
      if (parts.length == 2) {
        return Duration(minutes: parts[0], seconds: parts[1]);
      }
    } catch (_) {}
    return Duration.zero;
  }

  Future<void> startDownload(
    String filename, {
    required String videoId,
    required String url,
    String? audioUrl, // If provided, we merge
    String? thumbnailUrl,
  }) async {
    final settings = _ref.read(settingsProvider);
    if (settings.wifiOnly) {
      final connectivity = await Connectivity().checkConnectivity();
      if (!connectivity.contains(ConnectivityResult.wifi)) {
        throw Exception(
          'WiFi only mode enabled. Please connect to WiFi or disable the setting.',
        );
      }
    }

    final directory = await getApplicationDocumentsDirectory();
    final downloadDir = Directory('${directory.path}/Downloads');
    await downloadDir.create(recursive: true);

    final finalPath = '${downloadDir.path}/$filename';

    // Creating a task ID
    final taskId = '$videoId-${DateTime.now().millisecondsSinceEpoch}';

    final task = DownloadTask(
      taskId: taskId,
      url: url,
      filename: filename,
      directory: 'Downloads',
      metaData: thumbnailUrl != null
          ? jsonEncode({'thumbnail': thumbnailUrl})
          : '',
      updates: Updates.statusAndProgress,
    );

    _notifier.trackTask(task);

    // Manual Downloader (HamasDownloader is internal to dart_dlp, but we can use BackgroundDownloader or Dart's HttpClient)
    // Actually, dart_dlp exports HamasDownloader if needed, but its progress stream is tied to the instance.
    // Or we can simple http get since we are in foreground logic mostly? No, big files.
    // background_downloader is better for robust downloads, BUT we need the file paths to merge.

    // Let's use `HamasDownloader` since we have it via `dart_dlp` and it handles headers/cookies if engine set them.
    // Wait, `HamasDownloader` might require headers from engine.
    // The safest bet is using `DlpController` logic but manually.

    // Actually, `DlpController` is NOT capable of "Download Specific URL". It takes VideoData.
    // Use `HamasDownloader` directly? `dart_dlp.dart` exports it? No, looked like it didn't export HamasDownloader class directly?
    // "export 'src/core/downloader.dart' show DownloadProgress;" - It does NOT export the class!

    // Workaround: Use standard `FileDownloader` (background_downloader) since we kept it!
    // It works fine for direct URLs usually.
    // We just need to handle the merge step after.

    try {
      // Status Updating Wrapper
      Future<void> updateStatus(TaskStatus s) async =>
          await _notifier.onTaskStatusUpdate(TaskStatusUpdate(task, s));
      void updateProgress(double p) =>
          _notifier.onTaskProgressUpdate(TaskProgressUpdate(task, p));

      await updateStatus(TaskStatus.running);

      if (audioUrl != null) {
        // Merging Required
        final videoTemp = '${downloadDir.path}/$filename.video';
        final audioTemp = '${downloadDir.path}/$filename.audio';

        debugPrint('DownloadService: Downloading split streams...');

        // Download Video
        await FileDownloader().download(
          DownloadTask(
            url: url,
            filename: '$filename.video',
            directory: 'Downloads',
            updates: Updates.statusAndProgress,
          ),
          onProgress: (p) => updateProgress(p * 0.5), // First half
          onStatus: (s) {}, // Ignore
        );

        // Download Audio
        await FileDownloader().download(
          DownloadTask(
            url: audioUrl,
            filename: '$filename.audio',
            directory: 'Downloads',
            updates: Updates.statusAndProgress,
          ),
          onProgress: (p) => updateProgress(0.5 + p * 0.4), // Second half
          onStatus: (s) {},
        );

        // Mux
        debugPrint('DownloadService: Muxing...');
        updateProgress(0.95);

        await NativeMuxer.mux(
          videoPath: videoTemp,
          audioPath: audioTemp,
          outputPath: finalPath,
        );

        // Cleanup
        try {
          await File(videoTemp).delete();
          await File(audioTemp).delete();
        } catch (_) {}
      } else {
        // Direct Download
        await FileDownloader().download(
          DownloadTask(
            url: url,
            filename: filename,
            directory: 'Downloads',
            updates: Updates.statusAndProgress,
          ),
          onProgress: (p) => updateProgress(p),
          onStatus: (s) {},
        );
      }

      await updateStatus(TaskStatus.complete);
      updateProgress(1.0);
    } catch (e) {
      debugPrint('DownloadService: Error $e');
      await _notifier.onTaskStatusUpdate(
        TaskStatusUpdate(task, TaskStatus.failed, TaskException(e.toString())),
      );
    }
  }

  void dispose() {
    // _engine.close(); // If needed
  }
}
