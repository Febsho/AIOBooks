import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
from flask import Flask
import torrentstream


def enc(value):
    if isinstance(value, int): return b'i%de' % value
    if isinstance(value, bytes): return str(len(value)).encode()+b':'+value
    if isinstance(value, list): return b'l'+b''.join(map(enc,value))+b'e'
    return b'd'+b''.join(enc(k)+enc(value[k]) for k in sorted(value))+b'e'


class TorrentStreamTests(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory(); self.addCleanup(self.temp.cleanup)
        self.root=Path(self.temp.name); (self.root/'book').mkdir()
        (self.root/'book'/'a.mp3').write_bytes(b'abcdefghij')
        (self.root/'book'/'b.mp3').write_bytes(b'0123456789')
        raw=enc({b'info':{b'name':b'book', b'piece length':8, b'pieces':b'x'*80,
            b'files':[{b'length':10,b'path':[b'a.mp3']}, {b'length':5,b'path':[b'.pad',b'5']},
                      {b'length':10,b'path':[b'b.mp3']}]}})
        self.value=torrentstream.prepare(raw,'a'*40,[{'name':'book/a.mp3','size':10},
            {'name':'book/.pad/5','size':5},{'name':'book/b.mp3','size':10}],{'.mp3'})
        self.app=Flask(__name__)
        self.stack=[patch.object(torrentstream,'SEED',self.root),patch.object(torrentstream,'TIMEOUT',0),
                    patch.object(torrentstream.profiles,'uses_host',return_value=True)]
        for p in self.stack:p.start();self.addCleanup(p.stop)

    def response(self, states, header, index=1):
        def fake(action, **kw):
            if action=='info': return {'content_path':str(self.root/'book')}
            if action=='files': return [{'name':'book/a.mp3','index':0},{'name':'book/.pad/5','index':1},{'name':'book/b.mp3','index':2}]
            if action=='fileprio': return {'ok':True}
            return states
        with patch.object(torrentstream.qbt,'request',side_effect=fake), self.app.test_request_context(headers={'Range':header}):
            response=torrentstream.respond(self.value,self.value['files'][index]); response.direct_passthrough=False
            return response.status_code, response.get_data(), dict(response.headers)

    def test_padding_counts_towards_offsets(self):
        self.assertEqual(self.value['files'][1]['offset'],15)
        status,body,headers=self.response([0,2,2,0],'bytes=0-8')
        self.assertEqual((status,body),(206,b'012345678'))
        self.assertEqual(headers['Content-Range'],'bytes 0-8/10')

    def test_incomplete_and_seek(self):
        self.assertEqual(self.response([2,2,0,2],'bytes=0-8')[0],503)
        self.assertEqual(self.response([0,0,0,2],'bytes=9-9')[:2],(206,b'9'))
        self.assertEqual(self.response([2,2,2,2],'bytes=20-30')[0],416)

    def test_flags_are_only_toggled_when_disabled(self):
        with patch.object(torrentstream.qbt,'request',side_effect=[
                {'seq_dl':True,'f_l_piece_prio':False}, {'ok':True},
                {'seq_dl':True,'f_l_piece_prio':True}]) as call:
            torrentstream.enable('hash',{'seq_dl':True,'f_l_piece_prio':False})
            self.assertEqual([item.args[0] for item in call.call_args_list], ['info','firstlast','info'])

    def test_the_file_being_read_is_prioritized(self):
        rows=[{'name':'book/a.mp3','index':0},{'name':'book/.pad/5','index':1},{'name':'book/b.mp3','index':2}]
        with patch.object(torrentstream.qbt,'request',side_effect=[rows, {'ok':True}, {'ok':True}]) as call:
            torrentstream._preferred.clear()
            torrentstream.prefer(self.value,self.value['files'][1])
            torrentstream.prefer(self.value,self.value['files'][1])
            self.assertEqual(call.call_count,3)
            self.assertEqual(call.call_args_list[1].kwargs, dict(hash='a'*40,id='1',priority=0))
            self.assertEqual(call.call_args_list[2].kwargs, dict(hash='a'*40,id='2',priority=7))

    def test_expired_session_signs_in_again(self):
        answers=[torrentstream.qbt._Expired(),{'ok':True}]
        with patch.object(torrentstream.qbt,'_request',side_effect=answers) as call, \
             patch.object(torrentstream.qbt,'forget_session') as forget:
            self.assertEqual(torrentstream.qbt.request('list'),{'ok':True})
        self.assertEqual((call.call_count,forget.call_count),(2,1))

    def test_engine_stats_survive_a_missing_client(self):
        with patch.object(torrentstream.qbt,'request',side_effect=RuntimeError('qBittorrent is not configured.')):
            stats=torrentstream.engine_stats()
        self.assertFalse(stats['available'])
        self.assertEqual(stats['torrents'],0)

    def test_open_range_starts_before_last_piece(self):
        for headers in ({}, {'Range':'bytes=0-'}):
            states = [0,2,0,0]
            def fake(action, **kw):
                if action=='info': return {'content_path':str(self.root/'book')}
                if action=='files': return [{'name':'book/a.mp3','index':0},{'name':'book/.pad/5','index':1},{'name':'book/b.mp3','index':2}]
                if action=='fileprio': return {'ok':True}
                return states
            with patch.object(torrentstream.qbt,'request',side_effect=fake), patch.object(torrentstream,'POLL',0), self.app.test_request_context(headers=headers):
                response = torrentstream.respond(self.value,self.value['files'][1])
                self.assertEqual(response.status_code, 206 if headers else 200)
                chunks = iter(response.response)
                self.assertEqual(next(chunks), b'0')
                states[2] = 2
                self.assertEqual(next(chunks), b'12345678')
                states[3] = 2
                self.assertEqual(b''.join(chunks), b'9')
                response.close()
