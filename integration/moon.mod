name = "moonbitstack/moonkoog-integration"

version = "0.0.1"

// The peer programs that drive this library from another process. They are not published:
// `.moonignore` keeps this directory out of the package, and the workspace members below are
// what let them build against the working tree instead of a release.
import {
  "moonbitstack/moonkoog@0.7.1",
  "moonbitstack/moonmcp@0.2.3",
  "moonbitstack/moonmuse@0.2.2",
  "moonbitstack/moonstate@0.2.3",
  "moonbitstack/moona2a@0.2.2",
  "moonbitstack/moonacp@0.2.3",
  "moonbitstack/mooncat@0.21.3",
  "moonbitstack/moondb@0.3.3",
  "moonbitstack/moonpostgres@0.7.3",
  "moonbitlang/async@0.22.5",
}

source = "src"
