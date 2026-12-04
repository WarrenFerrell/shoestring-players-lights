from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from xml.dom import minidom

from qlc_deploy.common import configure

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
        configured = configure(self.laptop, self.pi, "development", PI_IP)
        target = universe_one(minidom.parseString(configured))
        self.assertEqual(target.getAttribute("Passthrough"), "True")
        inputs = target.getElementsByTagNameNS(NS, "Input")
        self.assertEqual(len(inputs), 1)
        self.assertEqual(dict(inputs[0].attributes.items()), {
            "Plugin": "ArtNet",
            "UID": PI_IP,
            "Line": "0",
            "Profile": "None",
        })
        self.assert_saved_usb_output(target)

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
                configured = configure(self.laptop, self.pi, mode, interface)
                self.assertEqual(without_replaced_mapping(configured), original)

    def test_embedded_css_and_javascript_keep_attribute_whitespace(self):
        expected = (
            '<style>\n.cue { color: red; }\n</style>\n'
            '<script>\r\n// Keep this newline\n'
            '\tif (ready && enabled) show("GO");\n</script>'
        )
        for mode, interface in (("development", PI_IP), ("production", None)):
            with self.subTest(mode=mode):
                configured = configure(self.laptop, self.pi, mode, interface)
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
                    copy = directory / (mode + ".qxw")
                    copy.write_bytes(configure(laptop.read_bytes(), pi.read_bytes(), mode, interface))
                    self.assertEqual(laptop.read_bytes(), self.laptop)
                    self.assertEqual(pi.read_bytes(), self.pi)
