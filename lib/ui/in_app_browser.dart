import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:url_launcher/url_launcher.dart';

/// Whether this platform can show web pages inside the app. Ubuntu has no
/// WPE WebKit packages for the Linux web view, so links open in the system
/// browser there.
bool get inAppBrowserSupported => Platform.isAndroid || Platform.isIOS || Platform.isMacOS || Platform.isWindows;

/// A web page shown inside the app, with only a back button on top.
class InAppBrowserScreen extends StatefulWidget {
  const InAppBrowserScreen({super.key, required this.uri});

  final Uri uri;

  @override
  State<InAppBrowserScreen> createState() => _InAppBrowserScreenState();
}

class _InAppBrowserScreenState extends State<InAppBrowserScreen> {
  InAppWebViewController? _web;
  String? _title;
  double _progress = 0;
  bool _canGoBack = false;
  Future<void> _back() async {
    if (_canGoBack && _web != null) {
      await _web!.goBack();
    } else if (mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _updateHistory() async {
    final can = await _web?.canGoBack() ?? false;
    if (mounted && can != _canGoBack) setState(() => _canGoBack = can);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // System back goes back in the page history first, then closes.
      canPop: !_canGoBack,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: BackButton(onPressed: _back),
          title: Text(_title ?? widget.uri.host, overflow: TextOverflow.ellipsis),
          bottom: _progress < 1
              ? PreferredSize(
                  preferredSize: const Size.fromHeight(2),
                  child: LinearProgressIndicator(value: _progress == 0 ? null : _progress, minHeight: 2),
                )
              : null,
        ),
        body: InAppWebView(
          initialUrlRequest: URLRequest(url: WebUri.uri(widget.uri)),
          initialSettings: InAppWebViewSettings(javaScriptEnabled: true, useShouldOverrideUrlLoading: true),
          onWebViewCreated: (c) => _web = c,
          onTitleChanged: (_, title) {
            if (title != null && title.isNotEmpty) setState(() => _title = title);
          },
          onProgressChanged: (_, p) => setState(() => _progress = p / 100),
          onUpdateVisitedHistory: (_, _, _) => _updateHistory(),
          // Phone, mail and app links cannot load in a web page: hand them to the OS.
          shouldOverrideUrlLoading: (_, action) async {
            final url = action.request.url;
            if (url == null || url.scheme == 'http' || url.scheme == 'https' || url.scheme == 'about') {
              return NavigationActionPolicy.ALLOW;
            }
            try {
              await launchUrl(url, mode: LaunchMode.externalApplication);
            } catch (_) {}
            return NavigationActionPolicy.CANCEL;
          },
        ),
      ),
    );
  }
}
