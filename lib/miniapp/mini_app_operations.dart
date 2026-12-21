import 'dart:async';
import 'dart:convert';

import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';

typedef MiniAppCall = Future<TdObject> Function(String action, TdObject args);

/// The WebView never supplies a TDLib method, account, bot ID or payment form ID.
/// On desktop this object lives in the main engine, one per tracked window.
class MiniAppOperations {
  MiniAppOperations(this.client, this.clientId, this.botId, this.active)
    : _directInvoice = null,
      _beforeSubmit = null;

  /// This path is reachable only from a native app route. WebView arguments
  /// never select the input invoice or the purchasing account.
  MiniAppOperations.checkout(
    this.client,
    this.clientId,
    this.active,
    TdObject invoice, {
    required Future<void> Function() this._beforeSubmit,
  }) : botId = 0,
       _directInvoice = Map.unmodifiable(invoice);
  final Future<void> Function()? _beforeSubmit;
  final TdObject? _directInvoice;
  final TdClient client;
  final int clientId, botId;
  final bool Function() active;
  TdObject? _form;
  String? _slug;
  String _order = '';
  Set<String> _shipping = {};
  bool _paying = false;

  Future<TdObject> _query(TdObject request) async {
    if (!active() || (botId <= 0 && _directInvoice == null)) {
      throw StateError('Inactive Mini App');
    }
    final result = await client.queryTo(
      request,
      clientId,
      timeout: const Duration(seconds: 35),
    );
    if (!active()) throw StateError('Inactive Mini App');
    return result;
  }

  Future<String> _identity(int id) async {
    final user = await _query({'@type': 'getUser', 'user_id': id});
    final username =
        (user.obj('usernames')?['active_usernames'] as List?)?.firstOrNull;
    return username == null
        ? "${user['first_name'] ?? ''} (#$id)"
        : '@$username';
  }

  Future<TdObject> call(String action, TdObject args) async {
    if (_directInvoice != null &&
        !const {'invoice', 'order', 'pay'}.contains(action)) {
      throw UnsupportedError(action);
    }
    final bot = {'bot_user_id': botId};
    switch (action) {
      case 'custom':
        final method = args['method'];
        final params = args['params'];
        if (method is! String || method.isEmpty || params is! Map) {
          return {'error': 'PARAMS_INVALID'};
        }
        try {
          final reply = await _query({
            '@type': 'sendWebAppCustomRequest',
            ...bot,
            'method': method,
            'parameters': jsonEncode(params),
          });
          return {'result': jsonDecode(reply['result'] as String)};
        } on TdError catch (e) {
          return {'error': e.message};
        }
      case 'checkWrite':
        try {
          await _query({'@type': 'canBotSendMessages', ...bot});
          return {'allowed': true};
        } on TdError catch (e) {
          if (e.code != 404) rethrow;
          return {'allowed': false, 'bot': await _identity(botId)};
        }
      case 'allowWrite':
        return _query({'@type': 'allowBotToSendMessages', ...bot});
      case 'checkPhone':
        final info = await _query({
          '@type': 'getUserFullInfo',
          'user_id': botId,
        });
        return {
          'blocked': info.obj('block_list')?.type == 'blockListMain',
          'bot': await _identity(botId),
        };
      case 'sendPhone':
        return _sendPhone(args['unblock'] == true);
      case 'invoice':
        if (_paying) throw StateError('Payment in progress');
        final slug = args['slug'] as String;
        _form = null;
        final form = await _query({
          '@type': 'getPaymentForm',
          'theme': args['theme'],
          'input_invoice':
              _directInvoice ?? {'@type': 'inputInvoiceName', 'name': slug},
        });
        final sellerId = form.int64('seller_bot_user_id') ?? 0;
        final seller =
            sellerId == 0 && _directInvoice?.type == 'inputInvoiceTelegram'
            ? 'Telegram'
            : await _identity(sellerId);
        if (form.int64('id') == null) throw const FormatException();
        _form = form;
        _slug = slug;
        _order = '';
        _shipping = {};
        var temporary = false;
        if (form.obj('type')?.objects('saved_credentials')?.isNotEmpty ==
            true) {
          final state = await _query({'@type': 'getTemporaryPasswordState'});
          temporary =
              state['has_password'] == true &&
              (state.integer('valid_for') ?? 0) > 30;
        }
        // Keep saved contact and address data in the owning account.
        final displayType = {...form.obj('type')!}..remove('saved_order_info');
        return {
          ...form,
          'type': displayType,
          'seller': seller,
          'temporary': temporary,
        };
      case 'order':
        final reply = await _query({
          '@type': 'validateOrderInfo',
          'input_invoice': _invoice(args),
          'order_info': args['info'],
          'allow_save': false,
        });
        _order = reply.str('order_info_id') ?? '';
        _shipping = {
          for (final option
              in reply.objects('shipping_options') ?? <TdObject>[])
            option['id'] as String,
        };
        return reply;
      case 'pay':
        final invoice = _invoice(args);
        final form = _form!;
        final type = form.obj('type')!;
        final shipping = args.str('shipping') ?? '';
        if (_paying ||
            (_shipping.isNotEmpty && !_shipping.contains(shipping))) {
          throw StateError('Invalid checkout');
        }
        final credentials = args.obj('credentials');
        if (type.type == 'paymentFormTypeRegular') {
          if (credentials == null ||
              !{
                'inputCredentialsNew',
                'inputCredentialsSaved',
              }.contains(credentials.type)) {
            throw StateError('Missing credentials');
          }
        } else if (!{
              'paymentFormTypeStars',
              'paymentFormTypeStarSubscription',
            }.contains(type.type) ||
            credentials != null) {
          throw StateError('Invalid invoice');
        }
        _paying = true;
        _form = null;
        var sending = false;
        try {
          if (credentials?.type == 'inputCredentialsSaved') {
            final id = credentials?['saved_credentials_id'];
            if (type
                    .objects('saved_credentials')
                    ?.any((item) => item['id'] == id) !=
                true) {
              throw StateError('Unknown payment method');
            }
            final password = args.str('password') ?? '';
            if (password.isNotEmpty) {
              final state = await _query({
                '@type': 'createTemporaryPassword',
                'password': password,
                'valid_for': 60,
              });
              if (state['has_password'] != true) {
                throw StateError('Temporary password unavailable');
              }
            }
          }
          // No request before this point can debit the account.
          final mark = _beforeSubmit;
          if (mark != null) await mark();
          if (!active()) throw StateError('Inactive Mini App');
          sending = true;
          final result = await _query({
            '@type': 'sendPaymentForm',
            'input_invoice': invoice,
            'payment_form_id': form['id'].toString(),
            'order_info_id': _order,
            'shipping_option_id': shipping,
            'credentials': credentials,
            'tip_amount': 0,
          });
          return {
            // Even a malformed response cannot establish that a payment
            // failed once the form reached Telegram.
            'status': result['success'] == true ? 'paid' : 'pending',
            'url': result.str('verification_url'),
          };
        } on TimeoutException {
          return {'status': sending ? 'pending' : 'failed'};
        } finally {
          _paying = false;
        }
      default:
        throw UnsupportedError(action);
    }
  }

  TdObject _invoice(TdObject args) {
    if (_form == null || args['slug'] != _slug || args['id'] != _form!['id']) {
      throw StateError('Stale invoice');
    }
    return _directInvoice ?? {'@type': 'inputInvoiceName', 'name': _slug};
  }

  Future<TdObject> _sendPhone(bool unblock) async {
    final me = await _query({'@type': 'getMe'});
    if ((me.str('phone_number') ?? '').isEmpty || me.int64('id') == null) {
      throw StateError('No contact');
    }
    if (unblock) {
      await _query({
        '@type': 'setMessageSenderBlockList',
        'sender_id': {'@type': 'messageSenderUser', 'user_id': botId},
        'block_list': null,
      });
    }
    final chat = await _query({
      '@type': 'createPrivateChat',
      'user_id': botId,
      'force': true,
    });
    final chatId = chat.int64('id')!;
    // Subscribe before sending so even an immediate acknowledgement is retained.
    final completed = <int, bool>{};
    final done = Completer<bool>();
    int? pending;
    final sub = client
        .subscribeAll(
          types: const {
            'updateMessageSendSucceeded',
            'updateMessageSendFailed',
          },
        )
        .listen((event) {
          final update = event.update;
          if (event.clientId != clientId ||
              update.obj('message')?.int64('chat_id') != chatId) {
            return;
          }
          final old = update.int64('old_message_id');
          if (old == null) return;
          final ok = update.type == 'updateMessageSendSucceeded';
          if (pending == null) completed[old] = ok;
          if (pending == old && !done.isCompleted) done.complete(ok);
        });
    try {
      final sent = await _query({
        '@type': 'sendMessage',
        'chat_id': chatId,
        'input_message_content': {
          '@type': 'inputMessageContact',
          'contact': {
            '@type': 'contact',
            'user_id': me['id'],
            'phone_number': me['phone_number'],
            'first_name': me['first_name'],
            'last_name': me['last_name'] ?? '',
            'vcard': '',
          },
        },
      });
      if (sent.type != 'message') return {'sent': false};
      final state = sent.obj('sending_state');
      if (state == null) return {'sent': true};
      if (state.type != 'messageSendingStatePending') return {'sent': false};
      pending = sent.int64('id')!;
      final ok =
          completed[pending] ??
          await done.future.timeout(
            const Duration(seconds: 30),
            onTimeout: () => false,
          );
      return {'sent': ok && active()};
    } finally {
      await sub.cancel();
    }
  }
}
