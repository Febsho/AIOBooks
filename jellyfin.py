"""A small Jellyfin-compatible facade over the profile-scoped local library."""
import json
import random
import re
import secrets
import subprocess
import time
import uuid
from datetime import datetime, timezone
from functools import wraps
from urllib.parse import quote

from flask import Blueprint, abort, jsonify, request
from werkzeug.exceptions import NotFound

import catalog
import library
import library_tools
import metadata_prefs
import portal
import profiles
import server
import signins
import streaming
import sync
import telemetry

bp = Blueprint('jellyfin', __name__)
NAMESPACE = uuid.UUID('cfc9e641-3e79-47ad-8435-665e819a0159')
SERVER_ID = uuid.uuid5(NAMESPACE, 'server').hex
VIEW_ID = uuid.uuid5(NAMESPACE, 'library').hex
TICKS = 10000000
PREPARE_WAIT = 30


def guid(value):
    return uuid.uuid5(NAMESPACE, value).hex


def header_token():
    if request.method in ('GET', 'HEAD') and request.endpoint in ('jellyfin.stream', 'jellyfin.image'):
        token = request.headers.get('X-Emby-Token', '') or request.headers.get('X-MediaBrowser-Token', '')
        # Finamp puts the token of a stream into the address and sends no header with it.
        if not token and request.endpoint == 'jellyfin.stream' and not request.headers.get('Authorization'):
            token = request.args.get('ApiKey', '') or request.args.get('api_key', '')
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
                Policy=dict(IsAdministrator=profiles.is_host() and not (request.user or {}).get('app'), IsDisabled=False, EnableAllFolders=True),
                Configuration=dict(PlayDefaultAudioTrack=True, DisplayMissingEpisodes=False))


_POLICY = dict.fromkeys((
    'IsHidden', 'EnableRemoteControlOfOtherUsers', 'EnableSharedDeviceControl', 'EnableLiveTvManagement',
    'EnableLiveTvAccess', 'EnableAudioPlaybackTranscoding', 'EnableVideoPlaybackTranscoding',
    'EnablePlaybackRemuxing', 'EnableContentDeletion', 'EnableSyncTranscoding', 'EnableMediaConversion',
    'EnablePublicSharing', 'ForceRemoteSourceTranscoding', 'EnableAllChannels'), False)
_POLICY.update(EnableUserPreferenceAccess=True, EnableRemoteAccess=True, EnableMediaPlayback=True,
               EnableContentDownloading=True, EnableAllDevices=True, EnableContentDeletionFromFolders=[],
               InvalidLoginAttemptCount=0, LoginAttemptsBeforeLockout=-1, MaxActiveSessions=0,
               RemoteClientBitrateLimit=0, SyncPlayAccess='None')
_CONFIGURATION = dict(SubtitleMode='Default', DisplayCollectionsView=False, EnableLocalPassword=False,
                      HidePlayedInLatest=False, RememberAudioSelections=True, RememberSubtitleSelections=True,
                      EnableNextEpisodeAutoPlay=True)


@bp.after_request
def complete(response):
    if (request.endpoint not in ('jellyfin.authenticate', 'jellyfin.me', 'jellyfin.get_user')
            or request.args.get('aio') == '1' or response.status_code != 200):
        return response
    data = response.get_json(silent=True)
    if not isinstance(data, dict):
        return response
    row = data.get('User', data)
    row['Policy'] = {**_POLICY, **row.get('Policy', {})}
    row['Configuration'] = {**_CONFIGURATION, **row.get('Configuration', {})}
    if 'SessionInfo' in data:
        now = stamp(time.time())
        data['SessionInfo'] = dict(dict(LastActivityDate=now, LastPlaybackCheckIn=now, IsActive=True,
                                        SupportsRemoteControl=False, SupportsMediaControl=False,
                                        HasCustomDeviceName=False), **data['SessionInfo'])
    response.set_data(json.dumps(data))
    return response


def stamp(seconds):
    return datetime.fromtimestamp(seconds, timezone.utc).strftime('%Y-%m-%dT%H:%M:%S.0000000Z')


def arg(name, default=''):
    """Query names are not case sensitive in Jellyfin, and clients differ."""
    name = name.casefold()
    return next((v for k, v in request.args.items() if k.casefold() == name), default)


def ids(value):
    return [x.replace('-', '').lower() for x in value.split(',') if x]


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
    cache = request.user.get('jellyfin_catalog', {})
    if value in cache:
        return cache[value], None
    for virtual in list(cache.values()):
        if value == track_id(virtual, 'virtual'):
            return virtual, 0
    abort(404)


def owned(item):
    """A catalog title that has been added since it was listed is now a library title."""
    if not item.get('virtual'):
        return item
    found = bp.owned_audio(item['book'])
    return catalog_items().get(found['id'], item) if found else item


def first_audio(item):
    return next((i for i, ext in enumerate(item['exts']) if ext in library._AUDIO), 0)


def probed(item, name, fetch=False):
    """Duration and chapters of a file, or None.

    A list must not read streamed files from Usenet or a torrent just to show their length."""
    path = item['directory'] / name
    try:
        if not path.exists():
            found = streaming.entry(item['directory'], name)
            if not found:
                return None
            if found[1].get('probe') or not fetch or found[0].get('type') == 'torrent':
                return found[1].get('probe')
        return library_tools.probe_file(path)
    except (OSError, ValueError, RuntimeError, KeyError, TypeError, subprocess.SubprocessError):
        return None


def lengths(item):
    """Seconds per audio file, or None while any of them is unknown."""
    if item['kind'] != 'audio':
        return None
    found = []
    for name, ext in zip(item['files'], item['exts']):
        if ext in library._AUDIO:
            probe = probed(item, name)
            if not probe:
                return None
            found.append(probe['duration'])
    return found or None


def no_userdata(**extra):
    return dict(IsFavorite=False, Played=False, PlaybackPositionTicks=0, PlayCount=0, **extra)


def userdata(item, index=None):
    account = sync.account(request.profile)
    record = account.get('items', {}).get(item['id'], {})
    seconds, position = 0, None
    if index is not None:
        position = [i for i, ext in enumerate(item['exts']) if ext in library._AUDIO].index(index)
    if record and item['kind'] == 'audio':
        durations = lengths(item)
        if durations:
            seconds = sync.to_seconds(item, record)[0]
            if position is not None:
                seconds = min(max(0, seconds - sum(durations[:position])), durations[position])
        elif (record.get('file') or 0) == (position or 0):
            seconds = record.get('value') or 0
    fav = item['id'] in account.get('jellyfinFavorites', [])
    return dict(PlaybackPositionTicks=int(seconds * TICKS), Played=record.get('done', 0) >= 1,
                PlayedPercentage=100 * record.get('done', 0), IsFavorite=fav,
                PlayCount=1 if record.get('done', 0) >= 1 else 0, Key=item['id'])


def virtual_dto(item, index=None):
    """A catalog title that is added when it is first played. It offers one stand-in track."""
    track = track_id(item, 'virtual')
    artists = [item['author']] if item['author'] else []
    artist_ids = [dict(Name=a, Id=guid('artist:' + a.casefold())) for a in artists]
    dto = dict(Name=item['title'], Id=item['id'], ServerId=SERVER_ID, Type='AudioBook', MediaType='Audio',
               IsFolder=True, ChildCount=1, ParentId=VIEW_ID, Artists=artists, ArtistItems=artist_ids,
               AlbumArtists=artist_ids, Genres=[], GenreItems=[], Overview='Catalog title — available on request',
               LocationType='Virtual', IsVirtualItem=True, CanDownload=True, UserData=no_userdata())
    if index is not None:
        del dto['ChildCount']
        dto.update(Id=track, Type='Audio', IsFolder=False, ParentId=item['id'], Album=item['title'],
                   AlbumId=item['id'], IndexNumber=1, Container='mp3',
                   MediaSources=[source(track, item['title'], 'mp3')])
    return dto


def item_dto(item, index=None, fetch=False):
    if item.get('virtual'):
        return virtual_dto(item, index)
    audio = item['kind'] == 'audio'
    is_track = index is not None
    identifier = track_id(item, item['files'][index]) if is_track else item['id']
    audio_indices = [i for i, ext in enumerate(item['exts']) if ext in library._AUDIO]
    probes = {i: probed(item, item['files'][i], fetch and is_track)
              for i in ([index] if is_track else audio_indices)} if audio else {}
    duration = sum(p['duration'] for p in probes.values()) if all(probes.values()) else 0
    name = item['files'][index].rsplit('.', 1)[0] if is_track else item['title']
    genres = library_tools.values(library._metadata(item['directory'])).get('genres', '')
    genres = [g.strip() for g in genres.split(',') if g.strip()]
    artist_ids = [dict(Name=item['author'], Id=guid('artist:' + item['author'].casefold()))] if item['author'] else []
    dto = dict(Genres=genres, GenreItems=[dict(Name=g, Id=guid('genre:' + g.casefold())) for g in genres], ArtistItems=artist_ids, Name=name, ServerId=SERVER_ID, Id=identifier, Type='Audio' if is_track else 'AudioBook' if audio else 'Book',
               MediaType='Audio' if audio else 'Book', IsFolder=audio and not is_track,
               ParentId=item['id'] if is_track else VIEW_ID, RunTimeTicks=int(duration*TICKS),
               Artists=[item['author']] if item['author'] else [], AlbumArtists=artist_ids,
               DateCreated=added(item), UserData=userdata(item, index), ImageTags={'Primary': '1'},
               CanDownload=True, SupportsMediaControl=True)
    if audio:
        chapters = []
        offset = 0
        for file_index, probe in probes.items():
            if not probe:
                continue
            chapters.extend(dict(Name=c.get('title') or item['files'][file_index],
                                 StartPositionTicks=int((offset + c['start']) * TICKS))
                            for c in probe.get('chapters', []))
            offset += probe.get('duration', 0)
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


def added(item):
    try:
        return stamp(item['directory'].stat().st_mtime)
    except OSError:
        return stamp(0)


def source(identifier, name, container, size=0, seconds=0):
    """Strict clients expect every one of these fields."""
    codec = dict(m4b='aac', m4a='aac').get(container, container)
    streams = [dict(Index=0, Type='Audio', Codec=codec, IsDefault=True, IsForced=False, IsExternal=False,
                    IsInterlaced=False, IsTextSubtitleStream=False, SupportsExternalStream=False)]
    return dict(Id=identifier, Name=name, Container=container, Protocol='Http', Type='Default', Size=size,
                RunTimeTicks=int(seconds * TICKS), SupportsDirectPlay=True, SupportsDirectStream=True,
                SupportsTranscoding=False, SupportsProbing=True, IsRemote=False, IsInfiniteStream=False,
                RequiresOpening=False, RequiresClosing=False, RequiresLooping=False,
                ReadAtNativeFramerate=False, IgnoreDts=False, IgnoreIndex=False, GenPtsInput=False,
                MediaStreams=streams if container in library._AUDIO else [])


def media_source(item, index, fetch=False):
    name = item['files'][index]
    identifier = track_id(item, name) if item['kind'] == 'audio' else item['id']
    try:
        size = (item['directory'] / name).stat().st_size
    except OSError:
        found = streaming.entry(item['directory'], name)
        size = found[1]['size'] if found else 0
    probe = probed(item, name, fetch) if item['kind'] == 'audio' else None
    return source(identifier, name, item['exts'][index], size, probe['duration'] if probe else 0)


def page(rows):
    try:
        start = max(0, int(arg('StartIndex', 0)))
        limit = max(0, min(1000, int(arg('Limit', 1000))))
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
        app_password = found is not None and portal.matches(server.identity(found, row), password)
        if not app_password and not server.password_matches(row, password):
            return jsonify(error='Wrong username or password'), 401
        if pending is not None:
            return jsonify(error='Your registration is awaiting host approval.', status='pending'), 403
        with server.lock:
            if server.users().get(found) != row: abort(401)
            account = server.identity(found, row)
            if app_password and not portal.matches(account, password): abort(401)
            token = secrets.token_urlsafe(32)
            authorization = request.headers.get('Authorization', '') or request.headers.get('X-Emby-Authorization', '')
            device = re.search(r'(?:^|[,\s])DeviceId\s*=\s*"([^"\r\n]{1,200})"', authorization, re.I)
            bp.sessions[token] = dict(username=found, account=account, generation=server.generation(row),
                                      until=time.time()+signins.LIFETIME, jellyfin=True,
                                      device=device.group(1) if device else '', token='', books=[], results={})
            if app_password: bp.sessions[token]['app'] = portal.mark(account)
            bp.sessions.remember(token)
            telemetry.record('signin', profile=account, outcome='ok', source='jellyfin')
        bp.limits.passed('login', 1, key)
        request.profile, request.username, request.user = account, found, bp.sessions[token]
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


@bp.get('/UserViews')
@bp.get('/Users/<uid>/Views')
@protected
def views(uid=None):
    if uid: verify_user(uid)
    # Music players only open music libraries.
    client = (request.headers.get('Authorization', '') or request.headers.get('X-Emby-Authorization', '')).lower()
    music = any('client="' + name in client for name in ('finamp', 'manet'))
    return page([dict(Name='Books', Id=VIEW_ID, ServerId=SERVER_ID, Type='CollectionFolder',
                      CollectionType='music' if music else 'books', IsFolder=True)])


def tracks(item, fetch=False):
    if item.get('virtual'):
        return [virtual_dto(item, 0)]
    if item['kind'] != 'audio':
        return []
    return [item_dto(item, i, fetch) for i, ext in enumerate(item['exts']) if ext in library._AUDIO]


def find(value):
    item, index = locate(value)
    real = owned(item)
    if real is not item:
        item, index = real, None if index is None else first_audio(real)
    return item, index


def catalog_rows(term, types, recursive):
    """Titles from the catalog that match a search but are not in the library yet."""
    if types and not types & {'audiobook', 'musicalbum', 'audio'}:
        return []
    rows = []
    try:
        books = metadata_prefs.books('audio', catalog.search(term[:130], 'audio', 'global'), q=term[:130])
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
            rows.append(virtual_dto(virtual))
            if recursive or 'audio' in types:
                rows.append(virtual_dto(virtual, 0))
    except (RuntimeError, ValueError):
        pass
    return rows


def order(rows, in_album):
    by = [x.casefold() for x in arg('SortBy').split(',') if x]
    reverse = arg('SortOrder').split(',')[0].lower() == 'descending'
    first = by[0] if by else ''
    if in_album and first in ('', 'parentindexnumber', 'indexnumber'):
        # Already in the order of the files, which a name sort would break (10 before 2).
        if reverse: rows.reverse()
    elif first == 'random':
        random.shuffle(rows)
    elif first == 'datecreated':
        rows.sort(key=lambda r: r.get('DateCreated', ''), reverse=reverse)
    else:
        rows.sort(key=lambda r: library.natural_key(r['Name']), reverse=reverse)
    return rows


@bp.get('/Items')
@bp.get('/Users/<uid>/Items')
@protected
def items(uid=None):
    if uid: verify_user(uid)
    query_user = arg('UserId')
    if query_user: verify_user(query_user)
    types = {x.casefold() for x in arg('IncludeItemTypes').split(',') if x}
    parent = arg('ParentId').replace('-', '').lower()
    recursive = arg('Recursive').lower() == 'true'
    wanted, albums = ids(arg('Ids')), ids(arg('AlbumIds'))
    term = arg('SearchTerm').casefold()
    in_album = False
    all_items = catalog_items()
    facet_items = [item for item in all_items.values() if
                   (item['author'] and guid('artist:' + item['author'].casefold()) == parent) or
                   any(guid('genre:' + g.strip().casefold()) == parent for g in
                       library_tools.values(library._metadata(item['directory'])).get('genres', '').split(',') if g.strip())]
    if wanted or albums:
        rows = []
        for value in (wanted + albums)[:200]:
            try:
                item, index = find(value)
            except NotFound:
                continue
            rows += tracks(item) if albums else [item_dto(item, index)]
        in_album = True
    elif parent and parent != VIEW_ID and not facet_items:
        item, index = find(parent)
        if index is not None: return page([])
        rows, in_album = tracks(item), True
    else:
        chosen = facet_items or list(all_items.values())
        rows = [item_dto(item) for item in chosen]
        if recursive or types == {'audio'}:
            rows += [row for item in chosen for row in tracks(item)]
    artist_ids = set(ids(arg('ArtistIds')) + ids(arg('AlbumArtistIds')))
    if artist_ids: rows = [r for r in rows if any(a['Id'] in artist_ids for a in r['ArtistItems'])]
    genre_ids = set(ids(arg('GenreIds')))
    if genre_ids: rows = [r for r in rows if any(g['Id'] in genre_ids for g in r['GenreItems'])]
    if term: rows = [r for r in rows if term in (r['Name']+' '+ ' '.join(r['Artists'])).casefold()]
    if term and not (wanted or albums) and (not parent or parent == VIEW_ID):
        rows += catalog_rows(term, types, recursive)
    if 'musicalbum' in types:
        for row in rows:
            if row['Type'] == 'AudioBook': row['Type'] = 'MusicAlbum'
    if types: rows = [r for r in rows if r['Type'].casefold() in types]
    media_types = {x.casefold() for x in arg('MediaTypes').split(',') if x}
    if media_types: rows = [r for r in rows if r['MediaType'].casefold() in media_types]
    filters = {x.casefold() for x in arg('Filters').split(',')}
    if arg('IsFavorite').lower() == 'true': filters.add('isfavorite')
    if 'isfavorite' in filters: rows = [r for r in rows if r['UserData']['IsFavorite']]
    if 'isplayed' in filters: rows = [r for r in rows if r['UserData']['Played']]
    if 'isunplayed' in filters: rows = [r for r in rows if not r['UserData']['Played']]
    if 'isresumable' in filters: rows = [r for r in rows if r['UserData']['PlaybackPositionTicks'] and not r['UserData']['Played']]
    return page(order(rows, in_album))


@bp.get('/Items/Latest')
@bp.get('/Users/<uid>/Items/Latest')
@protected
def latest(uid=None):
    if uid: verify_user(uid)
    try:
        limit = max(0, min(200, int(arg('Limit', 20))))
    except ValueError:
        abort(400)
    found = sorted(catalog_items().values(), key=added, reverse=True)[:limit]
    return jsonify([item_dto(item) for item in found])


@bp.get('/UserItems/Resume')
@bp.get('/Users/<uid>/Items/Resume')
@protected
def resume(uid=None):
    if uid: verify_user(uid)
    record = sync.account(request.profile).get('items', {})
    found = [item for key, item in catalog_items().items()
             if key in record and record[key].get('done', 0) < 1]
    found.sort(key=lambda item: record[item['id']].get('at', 0), reverse=True)
    return page([row for row in map(item_dto, found) if row['UserData']['PlaybackPositionTicks']])


@bp.get('/Items/<item_id>/Similar')
@bp.get('/Albums/<item_id>/Similar')
@bp.get('/Items/<item_id>/InstantMix')
@protected
def similar(item_id):
    return page([])


@bp.route('/Sessions/Capabilities', methods=['POST'])
@bp.route('/Sessions/Capabilities/Full', methods=['POST'])
@protected
def capabilities():
    return '', 204


@bp.get('/System/Info')
@protected
def system_info():
    return info()


@bp.get('/System/Endpoint')
@protected
def endpoint():
    return jsonify(IsLocal=False, IsInNetwork=False)


@bp.get('/QuickConnect/Enabled')
def quick_connect():
    return jsonify(False)


@bp.get('/Artists')
@bp.get('/Artists/AlbumArtists')
@bp.get('/Genres')
@bp.get('/MusicGenres')
@protected
def facets():
    query_user = arg('UserId')
    if query_user: verify_user(query_user)
    genre = request.path in ('/Genres', '/MusicGenres')
    entries = {}
    for item in catalog_items().values():
        dto = item_dto(item)
        for entry in dto['GenreItems' if genre else 'ArtistItems']:
            entries[entry['Id']] = dict(entry, ServerId=SERVER_ID, Type='MusicGenre' if genre else 'MusicArtist',
                                        IsFolder=True, UserData=no_userdata())
    term = arg('SearchTerm').casefold()
    rows = sorted((row for row in entries.values() if term in row['Name'].casefold()), key=lambda x:x['Name'].casefold(),
                  reverse=arg('SortOrder').lower() == 'descending')
    return page(rows)


@bp.get('/Items/<item_id>')
@bp.get('/Users/<uid>/Items/<item_id>')
@protected
def detail(item_id, uid=None):
    if uid: verify_user(uid)
    item, index = find(item_id)
    return jsonify(item_dto(item, index, fetch=True))


@bp.get('/Items/<item_id>/Images/<image_type>')
@bp.get('/Items/<item_id>/Images/<image_type>/<int:image_index>')
@protected
def image(item_id, image_type, image_index=0):
    if image_type.lower() != 'primary' or image_index != 0: abort(404)
    item, _ = find(item_id)
    if item.get('virtual'): abort(404)
    return bp.app_ref.view_functions['aio_library_cover'](item['id'])


def resolve_virtual(item):
    item = owned(item)
    if not item.get('virtual'): return item
    if request.method == 'HEAD': return None
    result = bp.app_ref.make_response(bp.play_audio(dict(catalogId=item['book']['id'], kind='audio', lang='')))
    data = result.get_json(silent=True) or {}
    if data.get('pick'):
        abort(409, description='No unambiguous supported release is available.')
    if result.status_code != 200: return None
    # Players rarely try again, so give the release time to open.
    deadline = time.monotonic() + PREPARE_WAIT
    while True:
        found = owned(item)
        if found is not item: return found
        if time.monotonic() >= deadline: return None
        time.sleep(.5)


def pending():
    return jsonify(error='Title is not ready yet.'), 503, {'Retry-After': '5'}


@bp.route('/Items/<item_id>/PlaybackInfo', methods=['GET', 'POST'])
@protected
def playback_info(item_id):
    item, index = locate(item_id)
    real = resolve_virtual(item)
    if real is None: return pending()
    if index is None or real is not item: index = first_audio(real)
    return jsonify(MediaSources=[media_source(real, index, fetch=True)], PlaySessionId=secrets.token_hex(16))


@bp.route('/Audio/<item_id>/stream', methods=['GET', 'HEAD'])
@bp.route('/Audio/<item_id>/stream.<extension>', methods=['GET', 'HEAD'])
@bp.route('/Items/<item_id>/Download', methods=['GET', 'HEAD'])
@bp.route('/Items/<item_id>/File', methods=['GET', 'HEAD'])
@bp.route('/Audio/<item_id>/universal', methods=['GET', 'HEAD'])
@protected
def stream(item_id, extension=None):
    item, index = locate(item_id)
    real = resolve_virtual(item)
    if real is None: return pending()
    if index is None or real is not item:
        index = first_audio(real) if real['kind'] == 'audio' else 0
    return bp.app_ref.view_functions['aio_library_media'](real['id'], index)


def update_position(item, index, ticks, played=None):
    try:
        seconds = max(0, int(ticks or 0)) / TICKS
    except (ValueError, TypeError, OverflowError): abort(400)
    ds = lengths(item)
    indices = [i for i, ext in enumerate(item['exts']) if ext in library._AUDIO]
    position = indices.index(index) if index is not None else None
    if item['kind'] != 'audio':
        record = dict(file=0, value=0, done=0)
    elif ds:
        record = sync.from_seconds(item, seconds + sum(ds[:position or 0]))
    else:
        # Lengths are not known yet: keep the track and the time in it, without reading every file.
        record = dict(file=position or 0, value=seconds, done=(position or 0) / max(1, len(indices)))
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
    item, index = find(data['ItemId'])
    if not item.get('virtual'):
        update_position(item, index, data.get('PositionTicks', 0))
    return '', 204


@bp.route('/UserPlayedItems/<item_id>', methods=['POST', 'DELETE'])
@bp.route('/Users/<uid>/PlayedItems/<item_id>', methods=['POST', 'DELETE'])
@protected
def played(item_id, uid=None):
    if uid: verify_user(uid)
    item, index = find(item_id)
    if item.get('virtual'): return jsonify(no_userdata(Key=item['id']))
    update_position(item, index, 0, request.method == 'POST')
    return jsonify(userdata(item, index))


@bp.route('/UserFavoriteItems/<item_id>', methods=['POST', 'DELETE'])
@bp.route('/Users/<uid>/FavoriteItems/<item_id>', methods=['POST', 'DELETE'])
@protected
def favorite(item_id, uid=None):
    if uid: verify_user(uid)
    item, index = find(item_id)
    if item.get('virtual'): return jsonify(no_userdata(Key=item['id']))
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
