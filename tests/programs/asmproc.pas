program asmproc;
uses Sync.Atomics;

function AddTwo(A, B: Int64): Int64; assembler; nostackframe;
asm
    movq %rdi, %rax
    addq %rsi, %rax
    ret
end;

function Tsc(): UInt64; assembler; nostackframe;
asm
    rdtsc
    shlq $32, %rdx
    orq %rdx, %rax
    ret
end;

function Swap32(X: Int64): Int64; assembler; nostackframe;
asm
    movq %rdi, %rax
    bswapl %eax
    ret
end;

var
  A, B: UInt64;
begin
  WriteLn(AddTwo(40, 2), ' ', AddTwo(-5, 5));
  A := Tsc();
  B := Tsc();
  WriteLn(B >= A, ' ', A > 0);
  WriteLn(Swap32(1));
end.
