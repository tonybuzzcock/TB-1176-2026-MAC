// TB1176Clap.h
// The three entry functions clap-wrapper links into every format.

#pragma once

bool tb1176_entry_init (const char* pluginPath);
void tb1176_entry_deinit();
const void* tb1176_entry_get_factory (const char* factoryId);
