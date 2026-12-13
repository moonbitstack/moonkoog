name = "moonbitstack/moonkoog-integration"

version = "0.0.1"

// The peer programs that drive this library from another process. They are not published:
// `.moonignore` keeps this directory out of the package, and the workspace members below are
// what let them build against the working tree instead of a release.
import {
  "moonbitstack/moonkoog@0.7.4",
  "moonbitstack/moonmcp@0.2.5",
  "moonbitstack/moonmuse@0.3.1",
  "moonbitstack/moonstate@0.2.5",
  "moonbitstack/moona2a@0.2.4",
  "moonbitstack/moonacp@0.2.5",
  "moonbitstack/mooncat@0.21.5",
  "moonbitstack/moondb@0.4.0",
  "moonbitstack/moonpostgres@0.7.3",
  "moonbitlang/async@0.22.5",
}

source = "src"
