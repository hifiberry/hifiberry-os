import pytest

NODES = '''	id 30, type PipeWire:Interface:Node/3
 		node.name = "alsa_input.platform-soc_sound.stereo"
	id 31, type PipeWire:Interface:Node/3
 		node.name = "effect_input.proc"
'''


@pytest.fixture
def analog(load, monkeypatch):
    module = load("analoginput/src/hifiberry_analoginput/main.py")
    monkeypatch.setattr(module, "RETRY_DELAY", 0)
    return module


@pytest.fixture
def links(commands, tmp_path):
    log = tmp_path / "links"

    def setup(nodes, link="true"):
        (tmp_path / "nodes").write_text(nodes)
        commands("pw-cli", f"cat {tmp_path}/nodes")
        commands("pw-link", f'echo "$*" >> {log}\n{link}')

    setup.log = lambda: log.read_text().splitlines() if log.exists() else []
    return setup


def status(function):
    with pytest.raises(SystemExit) as result:
        function()
    return result.value.code


def test_connects_both_channels(analog, links):
    links(NODES)
    assert status(analog.connect) == 0
    assert links.log() == [
        f"alsa_input.platform-soc_sound.stereo:capture_{channel} "
        f"effect_input.proc:playback_{channel}" for channel in ("FL", "FR")]


def test_disconnects_both_channels(analog, links):
    links(NODES)
    assert status(analog.disconnect) == 0
    assert [line.split()[0] for line in links.log()] == ["-d", "-d"]


def test_an_existing_connection_is_fine(analog, links):
    links(NODES, 'echo "failed to link ports: File exists" >&2; exit 1')
    assert status(analog.connect) == 0
    links(NODES, 'echo "no such port" >&2; exit 1')
    assert status(analog.connect) == 1


@pytest.mark.parametrize("missing", ["alsa_input", "effect_input"])
def test_fails_when_a_side_is_missing(analog, links, missing):
    links(NODES.replace(missing, "other"))
    assert status(analog.connect) == 1
    assert links.log() == []
