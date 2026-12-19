import unittest

from set_dev_server import with_url

YML = 'settings:\n  base:\n    SC_DEV_SERVER_URL: ""\n'


class SetDevServer(unittest.TestCase):
    def test_puts_the_address_in(self):
        for url in ("https://test.example/v1", "http://some-mac.local:8080/v1"):
            self.assertIn(f'SC_DEV_SERVER_URL: "{url}"', with_url(YML, url))

    def test_refuses_anything_else(self):
        for url in ("", "ftp://x/v1", 'https://x/"\nBAD: 1', "https://user:pw@x/v1", "https://x/v1?token=1"):
            with self.assertRaises(SystemExit, msg=url):
                with_url(YML, url)

    def test_refuses_an_unexpected_file(self):
        with self.assertRaises(SystemExit):
            with_url("nothing here", "https://x/v1")


if __name__ == "__main__":
    unittest.main()
