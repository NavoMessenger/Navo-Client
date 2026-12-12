import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/media/local_upload_preview.dart';
import 'package:navo/chat/chat_view_model.dart';
import 'package:navo/tdlib/td_models.dart';

void main() {
  test('a cached tiny rendition cannot replace the preferred clear rendition',(){
    final media=TDParse.photoAttachment({'sizes':[
      {'type':'s','width':90,'height':90,'photo':{'id':1,'local':{'path':'/cache/thumb.jpg','is_downloading_completed':true}}},
      {'type':'y','width':1280,'height':1280,'photo':{'id':2}}
    ]});
    expect(media.image?.id,2);
  });
  test(
    'photo selection uses an uploading original instead of a remote rendition',
    () {
      final media = TDParse.photoAttachment({
        'sizes': [
          {
            'type': 'y',
            'width': 1280,
            'height': 960,
            'photo': {'id': 1},
          },
          {
            'type': 'i',
            'width': 4032,
            'height': 3024,
            'photo': {
              'id': 2,
              'local': {'path': '/send/photo.jpg'},
              'remote': {'is_uploading_active': true},
            },
          },
        ],
      });
      expect(media.image?.id, 2);
      expect(media.image?.localPath, '/send/photo.jpg');
    },
  );

  test(
    'sender preview uses a full local source before upload and after acknowledgment',
    () async {
      final dir = await Directory.systemTemp.createTemp('navo-upload-preview-');
      addTearDown(() => dir.delete(recursive: true));
      final source = File('${dir.path}/image.jpg');
      await source.writeAsBytes(List.filled(100, 1));
      for (final active in [false, true]) {
        final ref = TdFileRef(
          id: 1,
          localPath: source.path,
          size: 100,
          localIsUploadSource: active,
          remoteIsUploadCompleted: !active,
        );
        expect(
          await verifiedLocalUploadPreview(ref, outgoing: true),
          source.path,
        );
      }
      await source.delete();
      expect(
        await verifiedLocalUploadPreview(
          TdFileRef(id: 1, localPath: source.path, localIsUploadSource: true),
        ),
        isNull,
      );
    },
  );
  test(
    'partial and undersized downloaded files cannot become clear previews',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'navo-partial-preview-',
      );
      addTearDown(() => dir.delete(recursive: true));
      final source = File('${dir.path}/partial');
      await source.writeAsBytes([1, 2, 3]);
      expect(
        await verifiedLocalUploadPreview(
          TdFileRef(
            id: 1,
            localPath: source.path,
            size: 100,
            remoteIsUploadCompleted: true,
          ),
          outgoing: true,
        ),
        isNull,
      );
      expect(
        await verifiedLocalUploadPreview(
          TdFileRef(
            id: 1,
            localPath: source.path,
            size: 3,
            localDownloadedSize: 3,
            localIsDownloadingActive: true,
          ),
          outgoing: true,
        ),
        isNull,
      );
      expect(
        await verifiedLocalUploadPreview(
          TdFileRef(
            id: 1,
            localPath: source.path,
            size: 3,
            localDownloadedPrefixSize: 2,
          ),
          outgoing: true,
        ),
        isNull,
      );
      expect(
        await verifiedLocalUploadPreview(
          TdFileRef(id: 1, localPath: source.path),
        ),
        isNull,
      );
    },
  );
  test(
    'photo history confirmation retains local source across file ID replacement',
    () {
      final vm = ChatViewModel(chatId: 1, title: 'test', markReadOnOpen: false);
      addTearDown(vm.dispose);
      Map<String, dynamic> message(bool pending) => {
        '@type': 'message',
        'id': 100,
        'chat_id': 1,
        'date': 1,
        'is_outgoing': true,
        if (pending) 'sending_state': {'@type': 'messageSendingStatePending'},
        'content': {
          '@type': 'messagePhoto',
          'photo': {
            'sizes': [
              {
                'type': 'x',
                'width': 1280,
                'height': 720,
                'photo': {
                  'id': pending ? 10 : 20,
                  'size': 100,
                  if (pending)
                    'local': {
                      'path': '/local/send/image.jpg',
                      'is_downloading_completed': false,
                    },
                  'remote': {
                    'is_uploading_active': pending,
                    'is_uploading_completed': !pending,
                  },
                },
              },
            ],
          },
        },
      };
      vm.mergeHistoryPageForTesting({
        'messages': [message(true)],
      });
      vm.mergeHistoryPageForTesting({
        'messages': [message(false)],
      });
      expect(vm.messages.single.image?.id, 20);
      expect(vm.messages.single.image?.localPath, '/local/send/image.jpg');
      expect(vm.messages.single.image?.localIsUploadSource, true);
    },
  );
}
