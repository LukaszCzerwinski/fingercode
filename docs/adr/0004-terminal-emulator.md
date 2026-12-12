# ADR 0004: Terminal emulator

## Decision
SwiftTerm (MIT), pinned to an exact version. Per the research it covers every requirement in spec section 5.6
except dropping a file to insert its quoted path, which a subclass adds without a fork.

## Alternatives
`libghostty-vt` (MIT) is released but is only a parser and state machine; the renderer would be ours to write.
It is the fallback if SwiftTerm fails the stage 2 compatibility tests.

## To confirm in stage 2 (untested so far)
Shift+Enter through the kitty keyboard protocol with a live CLI; 100,000-line scrollback performance;
OSC 7501 payload format.
