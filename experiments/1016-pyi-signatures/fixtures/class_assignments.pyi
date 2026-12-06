class Client:
    KIND = "http"
    __slots__ = ("x",)
    def fetch(self) -> int: ...
    alias = fetch
    type Result = int
    class Nested:
        VALUE = 1
