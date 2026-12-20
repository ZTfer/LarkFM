import 'package:flutter_test/flutter_test.dart';
import 'package:larkfm/data/models/app_settings_model.dart';
import 'package:larkfm/domain/entities/app_settings.dart';

void main() {
  test('Isar settings keep their singleton ID and domain defaults', () {
    final stored = AppSettingsModel();
    const defaults = AppSettings();
    expect(stored.id, 0);
    expect(stored.autoDownloadPolicy.name, defaults.autoDownloadPolicy.name);
    expect(stored.feedRefreshInterval.name, defaults.feedRefreshInterval.name);
    expect(stored.sleepTimer.name, defaults.sleepTimer.name);
    expect(stored.playbackSpeed, defaults.playbackSpeed);
    expect(stored.volume, defaults.volume);
    expect(stored.skipForwardTime, defaults.skipForwardTime);
    expect(stored.skipBackwardTime, defaults.skipBackwardTime);
    expect(stored.continuousPlay, defaults.continuousPlay);
    expect(stored.downloadOnFavorite, defaults.downloadOnFavorite);
    expect(stored.removePlayedDownloads, defaults.removePlayedDownloads);
    expect(stored.refreshOnCellular, defaults.refreshOnCellular);
    expect(stored.notifyOnNewEpisodes, defaults.notifyOnNewEpisodes);
    expect(stored.backgroundRefreshEnabled, defaults.backgroundRefreshEnabled);
    expect(stored.sleepTimerEndTimeMillis, defaults.sleepTimerEndTimeMillis);
  });

  test('Isar ordinals remain append-only and all names map both ways', () {
    void check(List<Enum> persisted, List<Enum> domain, String original) {
      final names = persisted.map((value) => value.name);
      expect(names, unorderedEquals(domain.map((value) => value.name)));
      final prefix = original.split(' ');
      expect(names.take(prefix.length), orderedEquals(prefix));
    }

    check(
      AutoDownloadPolicyEnum.values,
      AutoDownloadPolicy.values,
      'off latest1 latest2 latest3 latest5 latest10 past24h past7d past14d past30d all',
    );
    check(
      FeedRefreshIntervalEnum.values,
      FeedRefreshInterval.values,
      'manual hourly every3h every6h every12h daily',
    );
    check(
      SleepTimerEnum.values,
      SleepTimerOption.values,
      'off min5 min10 min15 min30 min45 min60 episodeEnd',
    );
  });
}
