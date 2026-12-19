import unittest
from unittest.mock import MagicMock, patch

from dotenv import dotenv_values
from varsnap import test

from app import serve


class PageCase(unittest.TestCase):
    def setUp(self) -> None:
        serve.app.config['TESTING'] = True
        self.app = serve.app.test_client()

    def test_index_load(self) -> None:
        self.page_test('/', b'')

    def test_share_meta_tags(self) -> None:
        self.page_test('/', b'<meta property="og:title" content="TITLE">')
        self.page_test('/', b'<meta property="og:url" content="http://localhost/">')
        self.page_test(
            '/',
            b'content="http://localhost/static/img/favicon/'
            b'android-chrome-512x512.png"',
        )

    def test_robots_load(self) -> None:
        self.page_test('/robots.txt', b'Sitemap: https://')

    @patch('builtins.open', side_effect=AssertionError('read from disk'))
    def test_text_files_served_from_memory(self, mock_open: MagicMock) -> None:
        self.page_test('/robots.txt', b'User-agent')
        self.page_test('/humans.txt', b'albertyw')
        mock_open.assert_not_called()

    def test_security_load(self) -> None:
        self.page_test('/.well-known/security.txt', b'Contact')

    def test_humans_load(self) -> None:
        self.page_test('/humans.txt', b'albertyw')

    def test_health_load(self) -> None:
        response = self.app.get('/health')
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.mimetype, 'application/json')
        self.assertEqual(response.get_json(), {'status': 'ok'})

    def test_sitemap_load(self) -> None:
        self.page_test('/sitemap.xml', b'')

    def test_not_found(self) -> None:
        response = self.app.get('/asdf')
        self.assertEqual(response.status_code, 404)
        self.assertIn(b'Not Found', response.get_data())

    def page_test(self, path: str, string: bytes) -> None:
        response = self.app.get(path)
        self.assertEqual(response.status_code, 200)
        self.assertIn(string, response.get_data())
        response.close()


class ValidateDebugCase(unittest.TestCase):
    def test_allows_debug_outside_production(self) -> None:
        self.assertTrue(serve.validate_debug('development', True))

    def test_allows_production_without_debug(self) -> None:
        self.assertFalse(serve.validate_debug('production', False))

    def test_rejects_debug_in_production(self) -> None:
        with self.assertRaises(RuntimeError):
            serve.validate_debug('production', True)


class TestIntegration(unittest.TestCase):
    def test_varsnap(self) -> None:
        config = dotenv_values('.env.production')
        serve.app.config['SERVER_NAME'] = config['SERVER_NAME']
        with serve.app.test_request_context(
            environ_overrides={'wsgi.url_scheme': 'https'},
        ):
            matches, logs = test()
        if matches is None:
            raise unittest.case.SkipTest('No Snaps found')  # pragma: no cover
        self.assertTrue(matches, logs)
