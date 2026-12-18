{
    Blaise MIR - a mid-level IR for the Blaise Object Pascal compiler.

    The switch of the optimiser.
}
unit mir.opt;

{ What blaise-mir writes without this switch is what every check compares
  with upstream's builds, and it does not change when a pass is added: each
  pass asks MirOpt.  The switch is off for a build made for a debugger,
  whose variables have to stay where their description says. }

interface

var
  { --mir-opt: the passes that make the code smaller and faster. }
  MirOpt: Boolean;

implementation

initialization
  MirOpt := False;

end.
