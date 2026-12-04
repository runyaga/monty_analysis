def fetch(class_: str, café: int = 3) -> str:
    '''Keep "quoted" docs.
Second line with \\ slash.'''
    ...
def absent() -> str: ...
def alias() -> str:
    '''Alias documentation.'''
    ...
class Docs:
    '''Class "quoted" docs.
Second class line.'''
    @staticmethod
    def method() -> str:
        '''Method "quoted" docs.
Second method line.'''
        ...
class NoDocs:
    @staticmethod
    def method() -> str: ...
