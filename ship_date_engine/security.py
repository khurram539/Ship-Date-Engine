"""Security helpers for Ship Date Engine."""

from pathlib import Path


class ValidationError(Exception):
    """Custom exception for validation errors."""

    def __init__(self, message: str, field: str = ""):
        self.message = message
        self.field = field
        super().__init__(self.message)


def sanitize_filename(filename: str) -> str:
    """Sanitize a filename to prevent path traversal attempts."""
    safe_name = Path(filename).name
    if (
        ".." in safe_name
        or "/" in safe_name
        or "\\" in safe_name
        or not safe_name.strip()
    ):
        raise ValidationError("Invalid filename", field="filename")
    return safe_name
