"""The PC gathers relay candidates without STUN when a relay is configured."""
import sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'packages/harness-overlay/voice'))
from pipecat.transports.smallwebrtc.connection import IceServer
from server import relay_first


def test_stun_is_dropped_when_a_relay_exists():
    servers = [IceServer(urls=['turn:relay.example:3478?transport=udp', 'turn:relay.example:3478?transport=tcp'], username='u', credential='c'),
               IceServer(urls=['stun:stun.example:3478'])]
    kept = relay_first(servers)
    assert [s.urls for s in kept] == [['turn:relay.example:3478?transport=udp', 'turn:relay.example:3478?transport=tcp']]
    assert kept[0].username == 'u' and kept[0].credential == 'c'


def test_stun_is_kept_when_there_is_no_relay():
    servers = [IceServer(urls='stun:stun.example:3478')]
    assert relay_first(servers) is servers


def test_mixed_entry_keeps_only_its_relay_urls():
    kept = relay_first([IceServer(urls=['stun:a:3478', 'turns:a:443'], username='u', credential='c')])
    assert [s.urls for s in kept] == [['turns:a:443']]
