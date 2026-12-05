from pathlib import Path
import re
from tempfile import TemporaryDirectory
import unittest
from xml.dom import minidom

from qlc_deploy.workspace import configure, configure_files

FIXTURES = Path(__file__).parent / "fixtures"
NS = "http://www.qlcplus.org/Workspace"
PI_IP = "192.0.2.10"


def universe_one(document):
    return next(node for node in document.getElementsByTagNameNS(NS, "Universe")
                if node.getAttribute("ID") == "0")


class WorkspaceXmlTests(unittest.TestCase):
    def setUp(self):
        self.laptop = (FIXTURES / "laptop.qxw").read_bytes()
        self.pi = (FIXTURES / "pi.qxw").read_bytes()

    def assert_saved_usb_output(self, target):
        outputs = target.getElementsByTagNameNS(NS, "Output")
        self.assertEqual(len(outputs), 1)
        saved = universe_one(minidom.parseString(self.pi))
        self.assertEqual(outputs[0].toxml(), saved.getElementsByTagNameNS(NS, "Output")[0].toxml())

    def test_development_replaces_mapping_and_enables_passthrough(self):
        for line in (0, 9):
            with self.subTest(line=line):
                configured = configure(self.laptop, self.pi, "development", PI_IP, artnet_universe=line)
                target = universe_one(minidom.parseString(configured))
                self.assertEqual(target.getAttribute("Passthrough"), "True")
                inputs = target.getElementsByTagNameNS(NS, "Input")
                self.assertEqual(len(inputs), 1)
                self.assertEqual(dict(inputs[0].attributes.items()), {
                    "Plugin": "ArtNet",
                    "UID": PI_IP,
                    "Line": str(line),
                    "Profile": "None",
                })
                self.assert_saved_usb_output(target)

    def test_development_rejects_an_ipv6_artnet_address(self):
        with self.assertRaisesRegex(ValueError, "Art-Net needs the Pi.*IPv4 address"):
            configure(self.laptop, self.pi, "development", "fe80::1%eth0", artnet_universe=0)

    def test_web_loader_whitespace_normalization_preserves_project_values(self):
        source = self.laptop.replace(b"// Keep this newline", b"// Keep  this newline")
        source = source.replace(b"</VirtualConsole>", b"<Notes>Left  stage\nRight stage</Notes></VirtualConsole>")
        configured = configure(source, self.pi, "production", None)
        # QLC+ 4.14 calls QString::simplified() on the XML received through Web Access.
        web_xml = re.sub(r"\s+", " ", configured.decode("utf-8")).strip()
        document = minidom.parseString(web_xml)
        caption = document.getElementsByTagNameNS(NS, "Label")[0].getAttribute("Caption")
        original_caption = minidom.parseString(source).getElementsByTagNameNS(NS, "Label")[0].getAttribute("Caption")
        self.assertEqual(caption, original_caption)
        self.assertEqual(document.getElementsByTagNameNS(NS, "Notes")[0].firstChild.data, "Left  stage\nRight stage")

    def test_production_removes_input_and_disables_passthrough(self):
        configured = configure(self.laptop, self.pi, "production", None)
        target = universe_one(minidom.parseString(configured))
        self.assertEqual(target.getAttribute("Passthrough"), "False")
        self.assertEqual(len(target.getElementsByTagNameNS(NS, "Input")), 0)
        self.assert_saved_usb_output(target)

    def test_unrelated_xml_is_unchanged_in_both_modes(self):
        def without_replaced_mapping(data):
            document = minidom.parseString(data)
            target = universe_one(document)
            if target.hasAttribute("Passthrough"):
                target.removeAttribute("Passthrough")
            for name in ("Input", "Output"):
                for mapping in target.getElementsByTagNameNS(NS, name):
                    target.removeChild(mapping)
            return document.toxml()

        original = without_replaced_mapping(self.laptop)
        for mode, interface in (("development", PI_IP), ("production", None)):
            with self.subTest(mode=mode):
                configured = configure(self.laptop, self.pi, mode, interface, artnet_universe=0)
                self.assertEqual(without_replaced_mapping(configured), original)

    def test_embedded_css_and_javascript_keep_attribute_whitespace(self):
        expected = (
            '<style>\n.cue { color: red; }\n</style>\n'
            '<script>\r\n// Keep this newline\n'
            '\tif (ready && enabled) show("GO");\n</script>'
        )
        for mode, interface in (("development", PI_IP), ("production", None)):
            with self.subTest(mode=mode):
                configured = configure(self.laptop, self.pi, mode, interface, artnet_universe=0)
                reloaded = minidom.parseString(configured)
                label = reloaded.getElementsByTagNameNS(NS, "Label")[0]
                self.assertEqual(label.getAttribute("Caption"), expected)

    def test_configured_copies_leave_both_source_files_unchanged(self):
        with TemporaryDirectory() as temporary:
            directory = Path(temporary)
            laptop = directory / "laptop.qxw"
            pi = directory / "pi.qxw"
            laptop.write_bytes(self.laptop)
            pi.write_bytes(self.pi)
            for mode, interface in (("development", PI_IP), ("production", None)):
                with self.subTest(mode=mode):
                    staged = directory / "configured.qxw"
                    copy = directory / (mode + ".qxw")
                    configure_files(laptop, pi, mode, interface, staged, copy_to=copy, artnet_universe=0)
                    self.assertEqual(copy.read_bytes(), staged.read_bytes())
                    self.assertEqual(staged.read_bytes(), configure(self.laptop, self.pi, mode, interface, artnet_universe=0))
                    self.assertEqual(laptop.read_bytes(), self.laptop)
                    self.assertEqual(pi.read_bytes(), self.pi)

    def test_refuses_to_write_either_source_as_an_output(self):
        with TemporaryDirectory() as temporary:
            directory = Path(temporary)
            laptop = directory / "laptop.qxw"
            pi = directory / "pi.qxw"
            staged = directory / "configured.qxw"
            laptop.write_bytes(self.laptop)
            pi.write_bytes(self.pi)
            for source in (laptop, pi):
                with self.subTest(source=source.name):
                    with self.assertRaisesRegex(ValueError, "must not overwrite"):
                        configure_files(laptop, pi, "production", None, source)
                    with self.assertRaisesRegex(ValueError, "must not overwrite"):
                        configure_files(laptop, pi, "production", None, staged, copy_to=source)
            self.assertFalse(staged.exists())
            self.assertEqual(laptop.read_bytes(), self.laptop)
            self.assertEqual(pi.read_bytes(), self.pi)
