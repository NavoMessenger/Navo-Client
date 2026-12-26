import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../components/toast.dart';
import '../l10n/app_localizations.dart';
import '../settings/app_lock_controller.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../components/confirm_dialog.dart';
import 'invoice_journal.dart';
import 'mini_app_checkout.dart';
import 'mini_app_operations.dart';
import 'mini_app_theme.dart';

export 'invoice_journal.dart';

// The Windows installer and MSIX share a build. Only an explicit
// APPMODEL_ERROR_NO_PACKAGE result establishes unpackaged execution.
bool _unpackagedWindows() {
  try {
    final name = DynamicLibrary.open('kernel32.dll')
        .lookupFunction<
          Int32 Function(Pointer<Uint32>, Pointer<Uint16>),
          int Function(Pointer<Uint32>, Pointer<Uint16>)
        >('GetCurrentPackageFullName');
    return using((arena) => name(arena<Uint32>(), nullptr) == 15700);
  } catch (_) {
    return false;
  }
}

final bool telegramDirectInvoiceSupported =
    const bool.fromEnvironment('NAVO_DIRECT_INVOICES') &&
    (Platform.isAndroid ||
        Platform.isMacOS ||
        (Platform.isWindows && _unpackagedWindows()));

final _opening = <int>{};

bool _active(TdClient client, int id) {
  final lock = AppLockController.shared;
  return client.isClientActiveForSlot(client.activeSlot, id) &&
      !lock.locked &&
      !lock.decoyMode;
}

Future<void> openMessageInvoice(
  BuildContext context,
  int chatId,
  int messageId, {
  required int clientId,
  TdClient? td,
}) async {
  final client = td ?? TdClient.shared;
  final id = clientId;
  if (!context.mounted || !_active(client, id)) return;
  final input = {
    '@type': 'inputInvoiceMessage',
    'chat_id': chatId,
    'message_id': messageId,
  };
  try {
    final message = await client.queryTo({
      '@type': 'getMessage',
      'chat_id': chatId,
      'message_id': messageId,
    }, id);
    final content = message.obj('content');
    if (message.int64('chat_id') != chatId ||
        message.int64('id') != messageId ||
        content == null ||
        content.type != 'messageInvoice') {
      throw const FormatException();
    }
    if (!_active(client, id) || !context.mounted) return;
    final receipt = content.int64('receipt_message_id') ?? 0;
    if (receipt != 0) {
      final details = await client.queryTo({
        '@type': 'getPaymentReceipt',
        'chat_id': chatId,
        'message_id': receipt,
      }, id);
      if (!_active(client, id) || !context.mounted) return;
      if (details.type != 'paymentReceipt') throw const FormatException();
      final type = details.obj('type')!;
      final price = miniAppPrice(
        type.type == 'paymentReceiptTypeStars'
            ? {
                '@type': 'paymentFormTypeStars',
                'star_count': type['star_count'],
              }
            : {
                ...type,
                'invoice': {
                  ...type.obj('invoice')!,
                  'price_parts': [
                    ...?type.obj('invoice')?.objects('price_parts'),
                    {'amount': type.int64('tip_amount') ?? 0},
                  ],
                },
              },
        type.obj('shipping_option'),
      );
      // Only a Telegram receipt linked from this exact message resolves it.
      final me = await client.queryTo({'@type': 'getMe'}, id);
      final prefs = await SharedPreferences.getInstance();
      if (!_active(client, id)) return;
      await prefs.setString(invoiceJournalKey(me.int64('id')!, input), 'paid');
      if (!context.mounted || !_active(client, id)) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(AppStrings.t(AppStringKeys.invoicePaid)),
          content: SelectableText(
            [
              details.obj('product_info')?.str('title'),
              price,
              DateTime.fromMillisecondsSinceEpoch(
                details.integer('date')! * 1000,
              ).toLocal().toString().split('.').first,
              type.str('credentials_title'),
              type.str('transaction_id'),
            ].whereType<String>().join('\n'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(MaterialLocalizations.of(ctx).closeButtonLabel),
            ),
          ],
        ),
      );
      return;
    }
    await openTelegramInvoiceCheckout(
      context,
      inputInvoice: input,
      clientId: id,
      td: client,
    );
  } catch (_) {
    if (_active(client, id) && context.mounted) {
      showToast(context, AppStringKeys.miniAppOpenFailed);
    }
  }
}

// Request disconnects and service errors may arrive after the charge.
String telegramPaymentErrorStatus(int code) =>
    code >= 400 && code < 500 && code != 408 ? 'failed' : 'pending';

bool telegramInvoicePriceMatches(
  TdObject input,
  TdObject form, {
  int? expectedUnlockStars,
}) {
  if (expectedUnlockStars != null) {
    return expectedUnlockStars > 0 &&
        input.type == 'inputInvoiceMessage' &&
        form.obj('type')?.type == 'paymentFormTypeStars' &&
        form.obj('type')?.int64('star_count') == expectedUnlockStars;
  }
  if (input.type != 'inputInvoiceTelegram') return true;
  final purpose = input.obj('purpose');
  final invoice = form.obj('type')?.obj('invoice');
  final parts = invoice?.objects('price_parts');
  if (purpose == null ||
      invoice == null ||
      parts == null ||
      parts.isEmpty ||
      invoice['currency'] != purpose['currency'] ||
      invoice['is_flexible'] == true ||
      (purpose.int64('amount') ?? 0) <= 0 ||
      parts.any((p) => p.int64('amount') == null)) {
    return false;
  }
  return parts.fold<int>(0, (sum, p) => sum + p.int64('amount')!) ==
      purpose.int64('amount');
}

Future<bool> _reviewPendingInvoice(
  BuildContext context,
  int account,
  TdObject invoice,
  TdClient client,
  int clientId,
  bool Function() active,
) async {
  Future<bool> dialog(String title, String content, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          scrollable: true,
          title: Text(AppStrings.t(title)),
          content: SelectableText(content),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(MaterialLocalizations.of(ctx).cancelButtonLabel),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(AppStrings.t(action)),
            ),
          ],
        ),
      ) ==
      true;
  final pending = AppStrings.t(AppStringKeys.invoicePending);
  if (!await dialog(
        AppStringKeys.monetizationTransactions,
        pending,
        AppStringKeys.invoiceReviewTransactions,
      ) ||
      !active()) {
    return false;
  }
  try {
    final rows = await recentInvoiceTransactions(
      account: account,
      invoice: invoice,
      query: (request) async {
        if (!active()) throw StateError('Inactive account');
        final response = await client.queryTo(request, clientId);
        if (!active()) throw StateError('Inactive account');
        return response;
      },
    );
    if (!context.mounted ||
        !active() ||
        ModalRoute.isCurrentOf(context) == false) {
      return false;
    }
    return await dialog(
      AppStringKeys.monetizationTransactions,
      [pending, ...rows].join('\n\n'),
      AppStringKeys.invoiceSeparateOrder,
    );
  } catch (_) {
    if (context.mounted && active()) {
      showToast(context, AppStringKeys.invoicePending);
    }
    return false;
  }
}

Future<bool?> openTelegramInvoiceCheckout(
  BuildContext context, {
  required TdObject inputInvoice,
  required int clientId,
  Future<void> Function()? validateBeforeSubmit,
  int? expectedUnlockStars,
  TdClient? td,
}) async {
  final client = td ?? TdClient.shared;
  bool active() => context.mounted && _active(client, clientId);
  if (!active() || !_opening.add(clientId)) return false;
  var submitted = false;
  String? journalKey;
  SharedPreferences? journal;
  try {
    final invoice = jsonDecode(jsonEncode(inputInvoice)) as TdObject;
    if (!const {
          'inputInvoiceName',
          'inputInvoiceMessage',
          'inputInvoiceTelegram',
        }.contains(invoice.type) ||
        (invoice.type == 'inputInvoiceTelegram' &&
            !telegramDirectInvoiceSupported)) {
      throw const FormatException();
    }
    final me = await client.queryTo({'@type': 'getMe'}, clientId);
    final account = me.int64('id')!;
    var key = invoiceJournalKey(account, invoice);
    final prefs = await SharedPreferences.getInstance();
    if (!context.mounted || !active()) return false;
    final previous = prefs.getString(key);
    if (previous == 'paid' &&
        invoice.obj('purpose')?.type ==
            'telegramPaymentPurposePremiumGiftCodes') {
      final separate = await confirmDialog(
        context,
        title: AppStringKeys.invoicePaid,
        message: AppStringKeys.invoiceSeparateOrder,
        confirmText: AppStringKeys.invoiceSeparateOrder,
      );
      if (!separate || !active()) return null;
      // Archive the old receipt before the new attempt takes its place.
      if (!await prefs.setString(
            '$key.paid.${DateTime.now().microsecondsSinceEpoch}',
            'paid',
          ) ||
          !active())
        return null;
    } else if (previous == 'pending' && repeatableInvoice(invoice)) {
      final separate = await _reviewPendingInvoice(
        context,
        account,
        invoice,
        client,
        clientId,
        active,
      );
      if (!separate || !context.mounted || !active()) return null;
      // A new order has its own submission marker. The original stays locked.
      key = '$key.separate.${DateTime.now().microsecondsSinceEpoch}';
    } else if (previous == 'pending' ||
        (previous == 'paid' && !repeatableInvoice(invoice))) {
      showToast(
        context,
        previous == 'paid'
            ? AppStringKeys.invoicePaid
            : AppStringKeys.invoicePending,
      );
      return previous == 'paid' ? true : null;
    }
    journalKey = key;
    journal = prefs;
    final operations = MiniAppOperations.checkout(
      client,
      clientId,
      active,
      invoice,
      beforeSubmit: () async {
        if (validateBeforeSubmit != null) await validateBeforeSubmit();
        if (submitted || !active() || !await prefs.setString(key, 'pending')) {
          throw StateError('Payment busy');
        }
        if (!active()) throw StateError('Inactive account');
        submitted = true;
      },
    );
    if (!context.mounted || !active()) return false;
    final slug = invoice.str('name') ?? '';
    final form = await operations.call('invoice', {
      'slug': slug,
      'theme': miniAppThemeParameters(context),
    });
    if (!telegramInvoicePriceMatches(
      invoice,
      form,
      expectedUnlockStars: expectedUnlockStars,
    )) {
      throw const FormatException();
    }
    miniAppPrice(form.obj('type')!);
    if (!context.mounted ||
        !active() ||
        ModalRoute.isCurrentOf(context) == false) {
      return false;
    }
    final checkout = MiniAppCheckout(
      paidMedia: expectedUnlockStars != null,
      form: form,
      slug: slug,
      external: (url) async =>
          active() &&
          paymentUrl(url) != null &&
          await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
      call: (action, args) async {
        if (!active()) throw StateError('Inactive account');
        if (action != 'pay') return operations.call(action, args);
        try {
          final receipt = await operations.call(action, args);
          if (submitted) {
            await prefs.setString(key, receipt.str('status') ?? 'pending');
          }
          return receipt;
        } on TdError catch (error) {
          if (!submitted) return {'status': 'failed'};
          final status = telegramPaymentErrorStatus(error.code);
          await prefs.setString(key, status);
          return {'status': status};
        } catch (_) {
          return {'status': submitted ? 'pending' : 'failed'};
        }
      },
    );
    final result = expectedUnlockStars != null
        ? await showGlassDialog<String>(
            context: context,
            title: AppStringKeys.paidMediaLabel,
            content: checkout,
          )
        : await showDialog<String>(
            context: context,
            barrierDismissible: false,
            builder: (_) => checkout,
          );
    final status = result ?? (submitted ? prefs.getString(key) : 'cancelled');
    if (!submitted) {
      await prefs.setString(
        key,
        status == 'pending'
            ? 'pending'
            : status == 'failed'
            ? 'failed'
            : 'cancelled',
      );
    }
    if (status == 'cancelled') return false;
    if (context.mounted && active()) {
      showToast(context, switch (status) {
        'paid' => AppStringKeys.invoicePaid,
        'failed' => AppStringKeys.invoiceFailed,
        _ => AppStringKeys.invoicePending,
      });
    }
    return switch (status) {
      'paid' => true,
      'failed' => false,
      _ => null,
    };
  } catch (_) {
    if (!submitted && journalKey != null && journal != null) {
      try {
        await journal.setString(journalKey, 'failed');
      } catch (_) {
        // Preflight failed before any transaction was submitted.
      }
    }
    if (context.mounted && active()) {
      showToast(
        context,
        submitted ? AppStringKeys.invoicePending : AppStringKeys.invoiceFailed,
      );
    }
    return submitted ? null : false;
  } finally {
    _opening.remove(clientId);
  }
}
