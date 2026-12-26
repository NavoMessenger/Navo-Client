"""Run against Telegram Test DC using a disposable database and a new private channel."""
import ctypes as c
import json, os, re, secrets, subprocess, tempfile, time, zipfile
from pathlib import Path

root = Path(__file__).resolve().parents[2]
lib = c.CDLL(str(root/'.tdlib-build/paid-probe/probe.dylib'))
lib.td_receive.argtypes = [c.c_double]
lib.td_receive.restype = lib.td_execute.restype = c.c_char_p
lib.td_execute(b'{"@type":"setLogVerbosityLevel","new_verbosity_level":0}')
client = lib.td_create_client_id()
events = []

def obj(kind, **fields):
    return {'@type':kind, **fields}

def wait(predicate, timeout=45):
    until = time.monotonic()+timeout
    while time.monotonic()<until:
        for i,e in enumerate(events):
            if predicate(e):
                return events.pop(i)
        raw = lib.td_receive(0.5)
        if raw:
            e = json.loads(raw)
            if '@extra' in e or e['@type'] in ('updateMessageSendSucceeded','updateMessageSendFailed','updateAuthorizationState'):
                events.append(e)
            if e['@type']=='updateConnectionState':
                print(e['state']['@type'])
    raise TimeoutError('TDLib event')

def call(kind, **fields):
    token = secrets.token_hex(6)
    lib.td_send(client,json.dumps(obj(kind,**fields,**{'@extra':token})).encode())
    r = wait(lambda e:e.get('@extra')==token)
    if r['@type']=='error':
        raise RuntimeError(kind,r['code'],r['message'])
    return r

def login(db):
    cfg = (root/'lib/config/secrets.dart').read_text()
    call('setTdlibParameters', use_test_dc=True, database_directory=str(db),
         api_id=int(re.search(r'apiId = (\d+)',cfg)[1]),
         api_hash=re.search(r"apiHash = '([^']+)'",cfg)[1],
         system_language_code='en', device_model='Desktop', application_version='1.0')
    while True:
        auth = wait(lambda e:e['@type']=='updateAuthorizationState')['authorization_state']
        state = auth['@type']
        print(state)
        if state=='authorizationStateReady':
            return
        if state=='authorizationStateWaitPhoneNumber':
            call('setAuthenticationPhoneNumber',phone_number='999663%04d'%secrets.randbelow(10000))
        elif state=='authorizationStateWaitCode':
            kind = auth['code_info']['type']
            print(kind['@type'],kind.get('length'))
            call('checkAuthenticationCode',code='3'*kind.get('length',5))
        elif state=='authorizationStateWaitRegistration':
            call('registerUser',first_name='Media Probe',disable_notification=True)
        elif state!='authorizationStateWaitTdlibParameters':
            raise RuntimeError(state)

def run(tmp):
    login(tmp/'db')
    chat = call('createNewSupergroupChat',title='Private media test '+secrets.token_hex(3),is_channel=True)
    cid = chat['id']
    try:
        info = call('getSupergroupFullInfo',supergroup_id=chat['type']['supergroup_id'])
        print('members',info['member_count'],'paid allowed',info['has_paid_media_allowed'])
        if info['member_count']!=1 or not chat['type']['is_channel']:
            raise RuntimeError('Unexpected channel')
        os.environ['NAVO_PROBE_CHAT']=str(cid)
        for name,content in samples(tmp):
            print('CASE',name)
            try:
                m = call('sendMessage',chat_id=cid,input_message_content=content,
                         options=obj('messageSendOptions',disable_notification=True,paid_message_star_count=0))
                if m.get('sending_state'):
                    event = wait(lambda e:e.get('old_message_id')==m['id'] and e['message']['chat_id']==cid)
                    if 'error' in event:
                        print('failed',event['error'])
                        if event['error']['code']==429: break
                        continue
                    m=event['message']
                result=call('getMessage',chat_id=cid,message_id=m['id'])['content']
                print('read',result['@type'],result.get('star_count'),[i['@type'] for i in result.get('media',[])])
            except RuntimeError as err:
                print(err)
                if 429 in err.args: break
            time.sleep(1.1)
    finally:
        call('deleteChat',chat_id=cid)
        print('temporary channel deleted')


def samples(tmp):
    def make(filename, src, *args):
        path = tmp/filename
        subprocess.run(['ffmpeg','-loglevel','error','-f','lavfi','-i',src,*args,str(path)],check=True)
        return obj('inputFileLocal',path=str(path))

    def upload(kind, file, **params):
        field = re.sub(r'(?<!^)(?=[A-Z])','_',kind).lower()
        media = obj('input'+kind,**{field:file},**params)
        return obj('inputMessage'+kind,**{field:media})

    pattern = 'testsrc2=size=320x320:rate=12:duration=2'
    tone = 'sine=frequency=440:duration=2:sample_rate=48000'
    size = dict(width=320,height=320)
    video = dict(**size,duration=2)
    photo = make('photo.jpg',pattern,'-frames:v','1')
    clip = make('clip.mp4',pattern,'-c:v','libx264','-movflags','+faststart')
    yield 'photo',upload('Photo',photo,**size)
    yield 'video',upload('Video',clip,**video,supports_streaming=True)
    with zipfile.ZipFile(tmp/'sample.zip','w') as z:
        z.writestr('sample.txt','Public test data')
    yield 'zip',upload('Document',obj('inputFileLocal',path=str(tmp/'sample.zip')),disable_content_type_detection=True)
    (tmp/'sample.txt').write_text('Public test data')
    yield 'txt',upload('Document',obj('inputFileLocal',path=str(tmp/'sample.txt')),disable_content_type_detection=True)
    with (tmp/'sample.pdf').open('wb') as stream:
        subprocess.run(['/usr/sbin/cupsfilter',str(tmp/'sample.txt')],stdout=stream,stderr=subprocess.DEVNULL,check=True)
    yield 'pdf',upload('Document',obj('inputFileLocal',path=str(tmp/'sample.pdf')),disable_content_type_detection=True)
    yield 'audio',upload('Audio',make('tone.mp3',tone),duration=2,title='Tone')
    yield 'voice',upload('VoiceNote',make('voice.ogg',tone,'-c:a','libopus'),duration=2)
    yield 'video_note',upload('VideoNote',make('note.mp4',pattern,'-c:v','libx264','-crf','27'),duration=2,length=320)
    yield 'gif',upload('Animation',make('animation.gif',pattern),**video)
    yield 'mp4_animation',upload('Animation',make('loop.mp4',pattern,'-c:v','libx264','-crf','30'),**video)
    yield 'sticker',upload('Sticker',make('sticker.webp','color=blue:s=512x512','-frames:v','1'),width=512,height=512)
    yield 'jpg_document',upload('Document',make('still.jpg',pattern,'-frames:v','1','-q:v','5'),disable_content_type_detection=True)
    yield 'mp4_document',upload('Document',make('file.mp4',pattern,'-c:v','libx264','-crf','32'),disable_content_type_detection=True)
    loc = obj('location',latitude=1.0,longitude=1.0)
    yield 'location',obj('inputMessageLocation',location=loc)
    yield 'venue',obj('inputMessageVenue',venue=obj('venue',location=loc,title='Test',address='Test'))
    yield 'contact',obj('inputMessageContact',contact=obj('contact',phone_number='+12025550123',first_name='Example'))
    yield 'dice',obj('inputMessageDice',emoji='🎲')
    yield 'poll',obj('inputMessagePoll',question=obj('formattedText',text='Test?'),
                     options=[obj('inputPollOption',text=obj('formattedText',text=v)) for v in ['A','B']],
                     is_anonymous=True,type=obj('inputPollTypeRegular'))
    for mode in ('empty-vector','empty-item'):
        control = upload('Document',obj('inputFileLocal',path=str(tmp/'sample.txt')),disable_content_type_detection=True)
        control['caption'] = obj('formattedText',text=mode)
        yield mode,control
    yield 'native_album',obj('inputMessagePaidMedia',star_count=1,paid_media=[
        obj('inputPaidMedia',type=obj('inputPaidMediaTypePhoto'),media=photo,**size),
        obj('inputPaidMedia',type=obj('inputPaidMediaTypeVideo',duration=2),media=clip,**size)])

if __name__=='__main__':
    with tempfile.TemporaryDirectory() as folder:
        try:
            run(Path(folder))
        finally:
            call('close')
            wait(lambda e:e.get('authorization_state',{}).get('@type')=='authorizationStateClosed')
