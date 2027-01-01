import pytest

CONFIG = '''music_directory "/music"
db_file "/db/database"
zeroconf_name "old"
audio_output {
\ttype "alsa"
\tmixer_type "software"
\tformat { }
}
audio_output {
\ttype "httpd"
}
'''
HARDWARE = {"mixer_type": "hardware", "mixer_device": "hw:1",
            "mixer_control": "Digital", "mixer_index": 0}


@pytest.fixture
def names():
    return [("player", "Living Room")]


@pytest.fixture
def mpd(load, names):
    return load("mpd/src/configure-mpd.py", configurator__hostname_utils={
        "get_hostnames_with_fallback": lambda: names[0]})


def update(mpd, tmp_path, text, *arguments):
    path = tmp_path / "mpd.conf"
    path.write_text(text)
    mpd.update_mpd_config_in_place(path, *arguments)
    return path.read_text()


def test_sets_the_hardware_mixer(mpd, tmp_path):
    result = update(mpd, tmp_path, CONFIG, HARDWARE, "Living Room")
    first = result.split("audio_output {")[1]
    assert 'mixer_type\t\t"hardware"' in first
    assert 'mixer_device\t\t"hw:1"' in first
    assert 'mixer_control\t\t"Digital"' in first
    assert "software" not in result
    assert 'zeroconf_name\t\t"Living Room"' in result and '"old"' not in result
    assert (tmp_path / "mpd.conf.bak").read_text() == CONFIG
    assert not (tmp_path / "mpd.conf.tmp").exists()


def test_a_second_run_changes_nothing(mpd, tmp_path):
    once = update(mpd, tmp_path, CONFIG, HARDWARE, "Name")
    assert update(mpd, tmp_path, once, HARDWARE, "Name") == once


def test_falls_back_to_the_software_mixer(mpd, tmp_path):
    result = update(mpd, tmp_path, CONFIG, {"mixer_type": "software"})
    assert 'mixer_type\t\t"software"' in result and "mixer_device" not in result
    assert 'zeroconf_name "old"' in result


def test_adds_a_missing_zeroconf_name(mpd, tmp_path):
    result = update(mpd, tmp_path, 'db_file "x"', {"mixer_type": "software"}, "Name")
    assert result == 'db_file "x"\nzeroconf_name\t\t"Name"\n'


@pytest.mark.parametrize("name, line", [
    ('A "B" \\ C', '"A \\"B\\" \\\\ C"'),
    ("50%hifi", '"50hifi"'),
    ("%%hh", '"hh"'),
    ("ä" * 40, '"' + "ä" * 31 + '"'),
])
def test_writes_difficult_names(mpd, name, line):
    assert mpd.format_zeroconf_name(name) == f"zeroconf_name\t\t{line}\n"


@pytest.mark.parametrize("found, expected", [
    (("player", "Living Room"), "Living Room"),
    (("player", ""), "player"),
    (("player", "localhost"), "player"),
    ((None, None), "HiFiBerry"),
])
def test_chooses_the_name(mpd, names, monkeypatch, found, expected):
    monkeypatch.setattr(mpd.socket, "gethostname", lambda: "localhost")
    names[0] = found
    assert mpd.get_pretty_hostname() == expected


def test_reads_the_mixer(mpd, commands):
    commands("config-soundcard", 'case "$*" in *--hw) echo 3;; *) echo Digital;; esac')
    assert mpd.get_hw_mixer_info() == {**HARDWARE, "mixer_device": "hw:3"}
    commands("config-soundcard", "exit 1")
    assert mpd.get_hw_mixer_info() == {"mixer_type": "software"}


def test_reads_the_directories(mpd, tmp_path):
    path = tmp_path / "mpd.conf"
    path.write_text("# music_directory \"/no\"\n" + CONFIG)
    assert mpd.parse_music_directory(path) == "/music"
    assert mpd.parse_db_file(path) == "/db/database"
    path.write_text("")
    assert mpd.parse_music_directory(path) == "/var/lib/mpd/music"


def test_links_the_network_shares(mpd, tmp_path):
    music, share = tmp_path / "music", tmp_path / "mnt" / "nas"
    share.mkdir(parents=True)
    music.mkdir()
    (music / "gone").symlink_to(tmp_path / "missing")
    (music / "own.flac").write_text("")
    for _ in range(2):
        mpd.manage_music_symlinks(str(music), [str(share), str(tmp_path / "absent")])
        assert sorted(path.name for path in music.iterdir()) == ["nas", "own.flac"]
        assert (music / "nas").resolve() == share
