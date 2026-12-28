extends RefCounted
## Lets a long calculation stop when its time for this frame is up and go on in the next one.
##
## Inside the calculation, between chunks of work:
##     if pacer.due():
##         await pacer.resumed
## The caller sets `deadline` and calls go_on() every frame until the work is done. With
## the default deadline nothing ever waits, and the calculation runs straight through.

signal resumed

const NEVER := 0x7FFFFFFFFFFFFFFF

var deadline := NEVER       ## Time.get_ticks_usec() at which to stop


func due() -> bool:
	return Time.get_ticks_usec() >= deadline


func go_on(until: int) -> void:
	deadline = until
	resumed.emit()
