// Logging to ~/Library/Logs/PoE2ZhHant-controller.log. Never call from a breakpoint handler: the thread it stopped may hold
// the malloc or stdio lock.
#pragma once
void zhctl_log(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
