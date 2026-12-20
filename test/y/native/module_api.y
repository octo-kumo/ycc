type Hidden = { n: long };
def internal() -> long { 1 }
def api() -> long { internal() }
export { api };
