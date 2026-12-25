from fastapi import Request


async def json_body(request: Request) -> dict:
    """Request JSON as a dict; anything else counts as empty, like the PHP input() helper."""
    try:
        data = await request.json()
    except Exception:
        return {}
    return data if isinstance(data, dict) else {}
