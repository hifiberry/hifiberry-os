import json

import pytest


@pytest.fixture
def raat(load, monkeypatch):
    class Soundcard:
        name = "DAC2 HD"

    module = load("raat/src/configure-raat.py",
                  configurator__soundcard={"Soundcard": Soundcard})
    monkeypatch.setattr(module, "get_uuid", lambda: "1234")
    return module


@pytest.mark.parametrize("name, model", [("DAC2 HD", "DAC+"), ("Digi2 Pro", "Digi+")])
def test_writes_the_configuration(raat, commands, tmp_path, monkeypatch, name, model):
    commands("aplay", 'echo "card 2: sndrpihifiberry [snd_rpi_hifiberry_dac], device 0"')
    commands("config-soundcard", 'case "$1" in --hw) echo 2;; *) echo Digital;; esac')
    monkeypatch.setattr(raat.Soundcard, "name", name)
    output = tmp_path / "new" / "raat.conf"
    monkeypatch.setattr("sys.argv", ["configure-raat", "-o", str(output)])
    raat.main()
    config = json.loads(output.read_text())
    assert (config["unique_id"], config["model"]) == ("1234", model)
    assert config["volume"]["device"] == "hw:2"
    assert config["volume"]["name"] == "Digital"
    formats = {(f["sample_rate"], f["bits_per_sample"])
               for f in config["output"]["supported_formats"]}
    assert (44100, 16) in formats and (192000, 32) in formats and len(formats) == 18


def test_reads_the_driver(raat, commands):
    commands("aplay", 'echo "card 2: x [snd_rpi_hifiberry_dac], device 0"')
    assert raat.get_driver_name() == "snd_rpi_hifiberry_dac"
    commands("aplay", "true")
    assert raat.get_driver_name() == "unknown"


def test_uses_software_volume_without_a_mixer(raat, commands):
    commands("config-soundcard", "exit 1")
    assert raat.get_volume_control() == {"type": "software"}
