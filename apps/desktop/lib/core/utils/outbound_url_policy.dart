import 'dart:io';

import 'package:larkfm/core/utils/app_exception.dart';

/// Rejects loopback, link-local, and private targets for user-supplied URLs.
class OutboundURLPolicy {
  static Uri require(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null) {
      throw AppException.validation('URL is not allowed');
    }
    return requireUri(uri);
  }

  static Uri requireResolved(Uri base, String location) {
    final resolved = base.resolve(location);
    return requireUri(resolved);
  }

  static Uri requireUri(Uri uri) {
    if (uri.scheme != 'http' && uri.scheme != 'https') {
      throw AppException.validation('Only http and https URLs are allowed');
    }
    if (uri.host.isEmpty || _blockedHost(uri.host)) {
      throw AppException.validation('URL host is not allowed');
    }
    return uri;
  }

  static bool _blockedHost(String host) {
    final normalized = host.toLowerCase().replaceAll(RegExp(r'\.$'), '');
    const names = {
      'localhost',
      'localhost.localdomain',
      'metadata.google.internal',
    };
    if (names.contains(normalized)) return true;
    if (normalized.endsWith('.localhost') || normalized.endsWith('.local')) {
      return true;
    }
    final address = InternetAddress.tryParse(normalized);
    if (address == null) return false;
    return _blockedAddress(address);
  }

  static bool _blockedAddress(InternetAddress address) {
    if (address.isLoopback || address.isLinkLocal || address.isMulticast) {
      return true;
    }
    final raw = address.rawAddress;
    if (address.type == InternetAddressType.IPv4 && raw.length == 4) {
      final a = raw[0];
      final b = raw[1];
      if (a == 0 || a == 10 || a == 127) return true;
      if (a == 169 && b == 254) return true;
      if (a == 172 && b >= 16 && b <= 31) return true;
      if (a == 192 && b == 168) return true;
      if (a == 100 && b >= 64 && b <= 127) return true;
      if (a >= 224) return true;
    }
    if (address.type == InternetAddressType.IPv6 && raw.isNotEmpty) {
      if ((raw[0] & 0xfe) == 0xfc) return true;
    }
    return false;
  }
}
