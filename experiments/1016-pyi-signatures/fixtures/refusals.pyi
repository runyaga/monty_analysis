from missing_dependency import Missing
from typing import Any

def opaque(x: Missing, y: Any, z = factory()) -> Missing: ...

if True:
    def conditional(x: int) -> int: ...
