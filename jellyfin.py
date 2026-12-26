"""A small Jellyfin-compatible facade over the profile-scoped local library."""
import re
import secrets
import subprocess
import time
import uuid
from functools import wraps
from urllib.parse import quote

from flask import Blueprint, abort, jsonify, request

import catalog
import library
import library_tools
import profiles
import server
import signins
import sync
import telemetry

bp = Blueprint('jellyfin', __name__)
NAMESPACE = uuid.UUID('cfc9e641-3e79-47ad-8435-665e819a0159')
SERVER_ID = uuid.uuid5(NAMESPACE, 'server').hex
VIEW_ID = uuid.uuid5(NAMESPACE, 'library').hex
TICKS = 10000000


def guid(value):
    return uuid.uuid5(NAMESPACE, value).hex


def header_token():
    if request.method == 'GET' and request.endpoint in ('jellyfin.stream', 'jellyfin.image'):
        token = request.headers.get('X-Emby-Token', '') or request.headers.get('X-MediaBrowser-Token', '')
        if token and len(token) <= 256:
            return token
    header = request.headers.get('Authorization', '') or request.headers.get('X-Emby-Authorization', '')
    if len(header) > 4096 or not header.lower().startswith(('mediabrowser ', 'emby ')):
        return ''
    match = re.search(r'(?:^|[,\s])Token\s*=\s*"([^"\r\n]{1,256})"', header, re.I)
    return match.group(1) if match else ''


def protected(fn):
    @wraps(fn)
    def wrapped(*args, **kwargs):
        if not getattr(request, 'jellyfin_token', False):
            abort(401)
        return fn(*args, **kwargs)
    return wrapped


def user_id():
    return guid('user:' + request.profile)


def verify_user(value):
    if value.replace('-', '').lower() != user_id():
        abort(404)


def user():
    return dict(Name=request.username, Id=user_id(), ServerId=SERVER_ID, HasPassword=True,
                HasConfiguredPassword=True, HasConfiguredEasyPassword=False,
                Policy=dict(IsAdministrator=profiles.is_host(), IsDisabled=False, EnableAllFolders=True),
                Configuration=dict(PlayDefaultAudioTrack=True, DisplayMissingEpisodes=False))


def catalog_items():
    return sync.titles()


def track_id(item, name):
    return guid('track:' + item['id'] + ':' + name)


def locate(value):
    value = value.replace('-', '').lower()
    for item in catalog_items().values():
        if value == item['id']:
            return item, None
        if item['kind'] == 'audio':
            for i, (name, ext) in enumerate(zip(item['files'], item['exts'])):
                if ext in library._AUDIO and value == track_id(item, name):
                    return item, i
    virtual = request.user.get('jellyfin_catalog', {}).get(value)
    if virtual:
        return virtual, None
    abort(404)


def lengths(item):
    return sync.durations(item) if item['kind'] == 'audio' else None


def userdata(item, index=None):
    record = sync.account(request.profile).get('items', {}).get(item['id'], {})
    seconds, total = sync.to_seconds(item, record) if item['kind'] == 'audio' else (0, 0)
    if index is not None:
        durations = lengths(item)
        audio_indices = [i for i, ext in enumerate(item['exts']) if ext in library._AUDIO]
        pos = audio_indices.index(index)
        seconds = max(0, seconds - sum((durations or [])[:pos]))
        if durations:
            seconds = min(seconds, durations[pos])
    fav = item['id'] in sync.account(request.profile).get('jellyfinFavorites', [])
    return dict(PlaybackPositionTicks=int(seconds * TICKS), Played=record.get('done', 0) >= 1,
                PlayedPercentage=100 * record.get('done', 0), IsFavorite=fav,
                PlayCount=1 if record.get('done', 0) >= 1 else 0, Key=item['id'])


def item_dto(item, index=None):
    if item.get('virtual'):
        return dict(Name=item['title'], Id=item['id'], ServerId=SERVER_ID, Type='AudioBook', MediaType='Audio',
                    IsFolder=False, ParentId=VIEW_ID, Artists=[item['author']] if item['author'] else [],
                    ArtistItems=[], Genres=[], GenreItems=[], Overview='Catalog title — available on request',
                    LocationType='Virtual', IsVirtualItem=True, CanDownload=True,
                    UserData=dict(IsFavorite=False, Played=False, PlaybackPositionTicks=0))
    audio = item['kind'] == 'audio'
    is_track = index is not None
    identifier = track_id(item, item['files'][index]) if is_track else item['id']
    ds = lengths(item) if audio else None
    audio_indices = [i for i, ext in enumerate(item['exts']) if ext in library._AUDIO]
    duration = (ds[audio_indices.index(index)] if ds and is_track else sum(ds) if ds else 0)
    name = item['files'][index].rsplit('.', 1)[0] if is_track else item['title']
    genres = library_tools.values(library._metadata(item['directory'])).get('genres', '')
    genres = [g.strip() for g in genres.split(',') if g.strip()]
    artist_ids = [dict(Name=item['author'], Id=guid('artist:' + item['author'].casefold()))] if item['author'] else []
    dto = dict(Genres=genres, GenreItems=[dict(Name=g, Id=guid('genre:' + g.casefold())) for g in genres], ArtistItems=artist_ids, Name=name, ServerId=SERVER_ID, Id=identifier, Type='Audio' if is_track else 'AudioBook' if audio else 'Book',
               MediaType='Audio' if audio else 'Book', IsFolder=audio and not is_track,
               ParentId=item['id'] if is_track else VIEW_ID, RunTimeTicks=int(duration*TICKS),
               Artists=[item['author']] if item['author'] else [], AlbumArtists=[],
               UserData=userdata(item, index), ImageTags={'Primary': '1'},
               CanDownload=True, SupportsMediaControl=True)
    if audio:
        chapters = []
        offset = 0
        for file_index in ([index] if is_track else audio_indices):
            try:
                probe = library_tools.probe_file(item['directory'] / item['files'][file_index])
                chapters.extend(dict(Name=c.get('title') or item['files'][file_index],
                                     StartPositionTicks=int((offset + c['start']) * TICKS))
                                for c in probe.get('chapters', []))
                offset += probe.get('duration', 0)
            except (OSError, ValueError, RuntimeError, KeyError, TypeError, subprocess.SubprocessError):
                continue
        dto['Chapters'] = chapters
    if is_track:
        dto.update(Album=item['title'], AlbumId=item['id'], IndexNumber=audio_indices.index(index)+1,
                   Container=item['exts'][index], MediaSources=[media_source(item, index)])
    elif audio:
        dto['ChildCount'] = len(audio_indices)
    else:
        dto['Container'] = item['exts'][0]
        dto['MediaSources'] = [media_source(item, 0)]
    return dto


def media_source(item, index):
    identifier = track_id(item, item['files'][index]) if item['kind'] == 'audio' else item['id']
    return dict(Id=identifier, Name=item['files'][index], Container=item['exts'][index],
                Protocol='Http', SupportsDirectPlay=True, SupportsDirectStream=True,
                SupportsTranscoding=False, IsRemote=False,
                MediaStreams=[dict(Index=0, Type='Audio', Codec=item['exts'][index])] if item['kind'] == 'audio' else [])


def page(rows):
    try:
        start = max(0, int(request.args.get('StartIndex', 0)))
        limit = max(0, min(1000, int(request.args.get('Limit', 1000))))
    except ValueError:
        abort(400)
    return jsonify(Items=rows[start:start+limit], TotalRecordCount=len(rows), StartIndex=start)


@bp.get('/System/Info/Public')
def info():
    return jsonify(LocalAddress=request.host_url.rstrip('/'), ServerName='AIOBooks', Version='10.10.0',
                   ProductName='AIOBooks', Id=SERVER_ID, StartupWizardCompleted=True)


@bp.route('/System/Ping', methods=['GET', 'POST'])
def ping():
    return 'Jellyfin Server'


@bp.get('/Users/Public')
def public_users():
    return jsonify([])


@bp.post('/Users/AuthenticateByName')
def authenticate():
    data = request.get_json(silent=True)
    if not isinstance(data, dict): abort(400)
    # First-party clients also need the HttpOnly cookie for media and profile switching.
    if request.args.get('aio') == '1':
        return bp.app_ref.view_functions['login']()
    name, password = data.get('Username'), data.get('Pw')
    if not isinstance(name, str) or not name or len(name) > 64 or not isinstance(password, str) or not password or len(password) > 200: abort(400)
    key = name.casefold()
    if not bp.limits.allow('login', [(request.remote_addr, 50), (key, 10), ('all', 240)], 300) or not bp.work.acquire(False):
        return bp.rate_limited()
    try:
        accounts = server.users()
        found = server.find_name(name, accounts)
        queue = server.pending(accounts) if found is None else {}
        pending = server.find_name(name, queue)
        row = accounts.get(found) if found is not None else queue.get(pending)
        if not server.password_matches(row, password):
            return jsonify(error='Wrong username or password'), 401
        if pending is not None:
            return jsonify(error='Your registration is awaiting host approval.', status='pending'), 403
        with server.lock:
            if server.users().get(found) != row: abort(401)
            account = server.identity(found, row)
            token = secrets.token_urlsafe(32)
            authorization = request.headers.get('Authorization', '') or request.headers.get('X-Emby-Authorization', '')
            device = re.search(r'(?:^|[,\s])DeviceId\s*=\s*"([^"\r\n]{1,200})"', authorization, re.I)
            bp.sessions[token] = dict(username=found, account=account, generation=server.generation(row),
                                      until=time.time()+signins.LIFETIME, jellyfin=True,
                                      device=device.group(1) if device else '', token='', books=[], results={})
            bp.sessions.remember(token)
            telemetry.record('signin', profile=account, outcome='ok', source='jellyfin')
        bp.limits.passed('login', 1, key)
        request.profile, request.username = account, found
        context = profiles.current.set(account)
        try:
            return jsonify(User=user(), AccessToken=token, ServerId=SERVER_ID,
                           SessionInfo=dict(Id=guid('session:'+token), UserId=user_id(), UserName=found,
                                            DeviceId=bp.sessions[token]['device'], ServerId=SERVER_ID))
        finally:
            profiles.current.reset(context)
    finally:
        bp.work.release()


@bp.post('/Sessions/Logout')
@protected
def logout():
    bp.sessions.pop(request.sid, None)
    return '', 204


@bp.get('/Users/Me')
@protected
def me():
    return jsonify(user())


@bp.get('/Users/<uid>')
@protected
def get_user(uid):
    verify_user(uid)
    return jsonify(user())


@bp.get('/Users/<uid>/Views')
@protected
def views(uid):
    verify_user(uid)
    return page([dict(Name='Books', Id=VIEW_ID, ServerId=SERVER_ID, Type='CollectionFolder',
                      CollectionType='books', IsFolder=True)])


@bp.get('/Items')
@bp.get('/Users/<uid>/Items')
@protected
def items(uid=None):
    if uid: verify_user(uid)
    query_user = request.args.get('UserId')
    if query_user: verify_user(query_user)
    parent = request.args.get('ParentId', '').replace('-', '').lower()
    all_items = catalog_items()
    facet_items = [item for item in all_items.values() if
                   (item['author'] and guid('artist:' + item['author'].casefold()) == parent) or
                   any(guid('genre:' + g.strip().casefold()) == parent for g in
                       library_tools.values(library._metadata(item['directory'])).get('genres', '').split(',') if g.strip())]
    if parent and parent != VIEW_ID and not facet_items:
        item, index = locate(parent)
        if item.get('virtual') or index is not None or item['kind'] != 'audio': return page([])
        rows = [item_dto(item, i) for i, ext in enumerate(item['exts']) if ext in library._AUDIO]
    elif facet_items:
        rows = [item_dto(item) for item in facet_items]
        if request.args.get('Recursive', '').lower() == 'true':
            rows += [item_dto(item, i) for item in facet_items if item['kind'] == 'audio'
                     for i, ext in enumerate(item['exts']) if ext in library._AUDIO]
    else:
        rows = [item_dto(item) for item in all_items.values()]
        if request.args.get('Recursive', '').lower() == 'true':
            rows += [item_dto(item, i) for item in all_items.values() if item['kind'] == 'audio'
                     for i, ext in enumerate(item['exts']) if ext in library._AUDIO]
    artist_ids = {x.replace('-', '').lower() for key in ('ArtistIds', 'AlbumArtistIds') for x in request.args.get(key, '').split(',') if x}
    if artist_ids: rows = [r for r in rows if any(a['Id'] in artist_ids for a in r['ArtistItems'])]
    genre_ids = {x.replace('-', '').lower() for x in request.args.get('GenreIds', '').split(',') if x}
    if genre_ids: rows = [r for r in rows if any(g['Id'] in genre_ids for g in r['GenreItems'])]
    term = request.args.get('SearchTerm', '').casefold()
    if term: rows = [r for r in rows if term in (r['Name']+' '+ ' '.join(r['Artists'])).casefold()]
    if term and (not parent or parent == VIEW_ID):
        try:
            books = catalog.search(term[:130], 'audio', 'global')
            for book in books:
                if bp.owned_audio(book): continue
                identifier = guid('catalog:' + request.profile + ':' + book['id'])
                virtual = dict(id=identifier, title=book['title'], author=book.get('author') or '',
                               virtual=True, book=book)
                with bp.gate:
                    cache = request.user.setdefault('jellyfin_catalog', {})
                    if len(cache) >= 500: cache.pop(next(iter(cache)))
                    cache[identifier] = virtual
                    request.user.setdefault('catalog', {})[book['id']] = book
                rows.append(item_dto(virtual))
        except (RuntimeError, ValueError):
            pass
    types = {x.casefold() for x in request.args.get('IncludeItemTypes', '').split(',') if x}
    if 'musicalbum' in types:
        for row in rows:
            if row['Type'] == 'AudioBook': row['Type'] = 'MusicAlbum'
    if types: rows = [r for r in rows if r['Type'].casefold() in types]
    media_types = {x.casefold() for x in request.args.get('MediaTypes', '').split(',') if x}
    if media_types: rows = [r for r in rows if r['MediaType'].casefold() in media_types]
    filters = {x.casefold() for x in request.args.get('Filters', '').split(',')}
    if 'isfavorite' in filters: rows = [r for r in rows if r['UserData']['IsFavorite']]
    if 'isplayed' in filters: rows = [r for r in rows if r['UserData']['Played']]
    if 'isunplayed' in filters: rows = [r for r in rows if not r['UserData']['Played']]
    if 'isresumable' in filters: rows = [r for r in rows if r['UserData']['PlaybackPositionTicks'] and not r['UserData']['Played']]
    rows.sort(key=lambda r:r['Name'].casefold(), reverse=request.args.get('SortOrder','').lower() == 'descending')
    return page(rows)


@bp.get('/Artists')
@bp.get('/Artists/AlbumArtists')
@bp.get('/Genres')
@bp.get('/MusicGenres')
@protected
def facets():
    query_user = request.args.get('UserId')
    if query_user: verify_user(query_user)
    genre = request.path in ('/Genres', '/MusicGenres')
    entries = {}
    for item in catalog_items().values():
        dto = item_dto(item)
        for entry in dto['GenreItems' if genre else 'ArtistItems']:
            entries[entry['Id']] = dict(entry, ServerId=SERVER_ID, Type='MusicGenre' if genre else 'MusicArtist',
                                        IsFolder=True, UserData=dict(IsFavorite=False, Played=False, PlaybackPositionTicks=0))
    term = request.args.get('SearchTerm', '').casefold()
    rows = sorted((row for row in entries.values() if term in row['Name'].casefold()), key=lambda x:x['Name'].casefold(),
                  reverse=request.args.get('SortOrder', '').lower() == 'descending')
    return page(rows)


@bp.get('/Items/<item_id>')
@bp.get('/Users/<uid>/Items/<item_id>')
@protected
def detail(item_id, uid=None):
    if uid: verify_user(uid)
    item, index = locate(item_id)
    return jsonify(item_dto(item, index))


@bp.get('/Items/<item_id>/Images/<image_type>')
@bp.get('/Items/<item_id>/Images/<image_type>/<int:image_index>')
@protected
def image(item_id, image_type, image_index=0):
    if image_type.lower() != 'primary' or image_index != 0: abort(404)
    item, _ = locate(item_id)
    if item.get('virtual'): abort(404)
    return bp.app_ref.view_functions['aio_library_cover'](item['id'])


def resolve_virtual(item):
    if not item.get('virtual'): return item
    if request.method == 'HEAD': return None
    result = bp.app_ref.make_response(bp.play_audio(dict(catalogId=item['book']['id'], kind='audio', lang='')))
    data = result.get_json(silent=True) or {}
    if data.get('pick'):
        abort(409, description='No unambiguous supported release is available.')
    if result.status_code != 200: return None
    deadline = time.monotonic() + 5
    while True:
        owned = bp.owned_audio(item['book'])
        if owned:
            found = catalog_items().get(owned['id'])
            if found: return found
        if time.monotonic() >= deadline: break
        time.sleep(.25)
    return None


def pending():
    return jsonify(error='Title is not ready yet.'), 503, {'Retry-After': '5'}


@bp.route('/Items/<item_id>/PlaybackInfo', methods=['GET', 'POST'])
@protected
def playback_info(item_id):
    item, index = locate(item_id)
    item = resolve_virtual(item)
    if item is None: return pending()
    if index is None:
        index = next((i for i, ext in enumerate(item['exts']) if ext in library._AUDIO), 0)
    return jsonify(MediaSources=[media_source(item, index)], PlaySessionId=secrets.token_hex(16))


@bp.route('/Audio/<item_id>/stream', methods=['GET', 'HEAD'])
@bp.route('/Audio/<item_id>/stream.<extension>', methods=['GET', 'HEAD'])
@bp.route('/Items/<item_id>/Download', methods=['GET', 'HEAD'])
@protected
def stream(item_id, extension=None):
    item, index = locate(item_id)
    item = resolve_virtual(item)
    if item is None: return pending()
    if index is None:
        index = next((i for i, ext in enumerate(item['exts']) if ext in library._AUDIO), 0) if item['kind'] == 'audio' else 0
    return bp.app_ref.view_functions['aio_library_media'](item['id'], index)


def update_position(item, index, ticks, played=None):
    try:
        seconds = max(0, int(ticks or 0)) / TICKS
    except (ValueError, TypeError, OverflowError): abort(400)
    ds = lengths(item)
    if index is not None and ds:
        indices = [i for i, ext in enumerate(item['exts']) if ext in library._AUDIO]
        seconds += sum(ds[:indices.index(index)])
    record = sync.from_seconds(item, seconds) if item['kind'] == 'audio' else dict(file=0, value=0, done=0)
    if played is not None:
        record.update(done=1.0 if played else 0.0, fileDone=played)
        if not played: record.update(file=0, value=0)
    record['at'] = int(time.time()*1000)
    def keep(account):
        previous = account.setdefault('items', {}).get(item['id'], {})
        record['seen'] = previous.get('seen', {})
        account['items'][item['id']] = record
    sync.change(request.profile, keep)
    if sync.connections(request.profile): sync.wake(request.profile, item['id'])


@bp.route('/Sessions/Playing', methods=['POST'])
@bp.route('/Sessions/Playing/Progress', methods=['POST'])
@bp.route('/Sessions/Playing/Stopped', methods=['POST'])
@protected
def progress():
    data = request.get_json(silent=True)
    if not isinstance(data, dict) or not isinstance(data.get('ItemId'), str): abort(400)
    item, index = locate(data['ItemId'])
    update_position(item, index, data.get('PositionTicks', 0))
    return '', 204


@bp.route('/Users/<uid>/PlayedItems/<item_id>', methods=['POST', 'DELETE'])
@protected
def played(uid, item_id):
    verify_user(uid)
    item, index = locate(item_id)
    update_position(item, index, 0, request.method == 'POST')
    return jsonify(userdata(item, index))


@bp.route('/Users/<uid>/FavoriteItems/<item_id>', methods=['POST', 'DELETE'])
@protected
def favorite(uid, item_id):
    verify_user(uid)
    item, index = locate(item_id)
    def edit(account):
        favorites = set(account.get('jellyfinFavorites', []))
        if request.method == 'POST': favorites.add(item['id'])
        else: favorites.discard(item['id'])
        account['jellyfinFavorites'] = sorted(favorites)
    sync.change(request.profile, edit)
    return jsonify(userdata(item, index))


def install(app, sessions, limits, work, rate_limited, gate, owned_audio, play_audio):
    bp.gate, bp.owned_audio, bp.play_audio = gate, owned_audio, play_audio
    bp.sessions, bp.limits, bp.work, bp.rate_limited, bp.app_ref = sessions, limits, work, rate_limited, app
    app.register_blueprint(bp)
