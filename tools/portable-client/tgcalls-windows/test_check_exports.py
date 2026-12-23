import unittest

from check_exports import check_exports


HEADER = """
// call_engine_unused()
/* void call_engine_deprecated(void); */
#define SAMPLE() call_engine_helper()
CALL_ENGINE_API void *call_engine_create(
    const char *name);
CALL_ENGINE_API void call_engine_destroy (void *);
"""
LISTING = """
    ordinal hint RVA      name
          1    0 0000ABCD call_engine_create
          2    1 0000abcd call_engine_destroy
"""


class ExportTests(unittest.TestCase):
    def test_exact_api(self):
        self.assertEqual(check_exports(HEADER, LISTING), 2)

    def test_missing_export(self):
        with self.assertRaisesRegex(ValueError, "Missing exports: .*call_engine_destroy"):
            check_exports(HEADER, LISTING.replace("call_engine_destroy", "call_engine_other"))

    def test_cpp_symbol(self):
        with self.assertRaisesRegex(ValueError, "Unexpected exports: .*WebRTC"):
            check_exports(HEADER, LISTING + "  3 A 00001234 ?WebRTC@@YAXXZ\n")

    def test_empty_input(self):
        with self.assertRaises(ValueError):
            check_exports("", "")
        with self.assertRaises(ValueError):
            check_exports(HEADER, "")
