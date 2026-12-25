"""FastAPI application: the same REST API as the PHP backend, under /api."""
import logging

from fastapi import Depends, FastAPI, Request
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from fastapi.staticfiles import StaticFiles
from starlette.exceptions import HTTPException as StarletteHTTPException

from . import backup, licence
from .config import CONFIG
from .routes import auth, licence as licence_routes, masters, parties, products, purchases, quotations, sales, stock, users
from .security import admin
from .util import HttpError, ok

VERSION = '1.0.0'
log = logging.getLogger('api')

app = FastAPI(title='Textile Inventory POS', version=VERSION, docs_url='/api/docs', openapi_url='/api/openapi.json')


def fail(message: str, status: int, errors=None) -> JSONResponse:
    return JSONResponse({'success': False, 'message': message, 'errors': errors}, status_code=status)


# Requests that still work when the AMC has lapsed (read-only). Everything else that changes data is refused, so a
# route added later is blocked by default instead of slipping through.
READ_ONLY_ALLOWED = {('POST', '/api/login'), ('POST', '/api/me/password'), ('POST', '/api/backups'), ('POST', '/api/licence')}
WRITE_METHODS = {'POST', 'PUT', 'PATCH', 'DELETE'}


@app.middleware('http')
async def amc_read_only(request: Request, call_next):
    path = request.url.path.rstrip('/')
    if request.method in WRITE_METHODS and path.startswith('/api/') and (request.method, path) not in READ_ONLY_ALLOWED:
        s = licence.current()
        if s.read_only:
            return JSONResponse({'success': False, 'message': s.message, 'errors': None, 'licence_state': s.state}, status_code=402)
    return await call_next(request)


# The desktop app doesn't need CORS; this lets the same Flutter app also run in a browser. Auth is a Bearer
# token (no cookies), so a foreign page can't ride on someone's session.
# Added after the licence check so it is the outermost layer and the 402 replies get CORS headers too.
app.add_middleware(CORSMiddleware, allow_origins=['*'], allow_methods=['*'], allow_headers=['*'])


@app.exception_handler(HttpError)
async def _http_error(_: Request, e: HttpError):
    return fail(e.message, e.status, e.errors)


@app.exception_handler(RequestValidationError)
async def _validation(_: Request, e: RequestValidationError):
    return fail('Invalid request', 422)


@app.exception_handler(StarletteHTTPException)
async def _starlette(_: Request, e: StarletteHTTPException):
    return fail('Route not found' if e.status_code == 404 else ('Method not allowed' if e.status_code == 405 else str(e.detail)), e.status_code)


@app.exception_handler(Exception)
async def _server_error(_: Request, e: Exception):
    log.exception('Unhandled error')
    return fail('Server error', 500)


@app.get('/api/ping')
def ping():
    """Lets the desktop app check that it has found the right server."""
    return ok({'app': 'textile-inventory-pos', 'version': VERSION, 'licence_state': licence.current().state})


@app.get('/api/backups')
def backups(_=Depends(admin)):
    return ok([{'file': f.name, 'when': w.strftime('%Y-%m-%d %H:%M'), 'size': f.stat().st_size} for w, f in backup.list_backups()])


@app.post('/api/backups')
def backup_now(_=Depends(admin)):
    try:
        f = backup.make_backup()
    except Exception as e:  # noqa: BLE001 - shown to the admin
        raise HttpError(f'Backup failed: {e}', 500)
    return ok({'file': f.name, 'folder': str(f.parent)}, f'Backup saved: {f.name}')


for r in (auth, licence_routes, users, masters, parties, products, purchases, quotations, sales, stock):
    app.include_router(r.router, prefix='/api')

app.mount('/uploads', StaticFiles(directory=f"{CONFIG['data_dir']}/uploads"), name='uploads')
