import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Utilitário centralizado para exibir notificações inferiores (SnackBars):
/// - Sempre possui botão "X" para fechar manualmente.
/// - Sempre fecha automaticamente após [duration] (mesmo com botão de ação ou acessibilidade).
/// - Ao disparar múltiplas movimentações rápidas, substitui imediatamente o aviso anterior
///   acompanhando o ritmo das ações e mantendo o tempo completo apenas no último aviso.
class AppSnackBar {
  static Timer? _dismissTimer;
  static int _showToken = 0;

  static void show(
    BuildContext context, {
    required String message,
    Color? backgroundColor,
    Duration duration = const Duration(milliseconds: 2400),
    IconData? icon,
    SnackBarAction? action,
    SnackBarBehavior behavior = SnackBarBehavior.floating,
    TextStyle? textStyle,
  }) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    showWithMessenger(
      messenger,
      message: message,
      backgroundColor: backgroundColor,
      duration: duration,
      icon: icon,
      action: action,
      behavior: behavior,
      textStyle: textStyle,
    );
  }

  static void showWithMessenger(
    ScaffoldMessengerState messenger, {
    required String message,
    Color? backgroundColor,
    Duration duration = const Duration(milliseconds: 2400),
    IconData? icon,
    SnackBarAction? action,
    SnackBarBehavior behavior = SnackBarBehavior.floating,
    TextStyle? textStyle,
  }) {
    _dismissTimer?.cancel();
    final currentToken = ++_showToken;

    // Substitui imediatamente qualquer aviso anterior e esvazia a fila
    messenger.removeCurrentSnackBar();
    messenger.clearSnackBars();

    final controller = messenger.showSnackBar(
      SnackBar(
        backgroundColor: backgroundColor,
        behavior: behavior,
        duration: duration,
        persist: false,
        showCloseIcon: true,
        closeIconColor: Colors.white,
        content: Row(
          children: [
            if (icon != null) ...[
              Icon(icon, color: Colors.white, size: 19),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Text(
                message,
                style: textStyle ??
                    GoogleFonts.inter(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
              ),
            ),
          ],
        ),
        action: action,
      ),
    );

    // Garantia adicional de fechamento automático após [duration] apenas para o aviso mais recente
    _dismissTimer = Timer(duration, () {
      if (_showToken == currentToken) {
        try {
          controller.close();
        } catch (_) {}
      }
    });
  }
}
