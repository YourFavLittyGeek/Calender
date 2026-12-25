import Application
import InMemoryStore

/// The store under test. `Packages/Persistence` shares the tests in this folder and has its own version of this function.
func makeTestStore() -> any PlanningRepository { InMemoryStore() }
