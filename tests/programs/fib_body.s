	xorl %eax, %eax
	movl $1, %ecx
	testq %rdi, %rdi
	jle .Lmirfib_done
.Lmirfib_loop:
	movq %rax, %rdx
	addq %rcx, %rdx
	movq %rcx, %rax
	movq %rdx, %rcx
	decq %rdi
	jnz .Lmirfib_loop
	xchgq %rax, %rcx
	movq %rcx, %rax
.Lmirfib_done:
	ret
