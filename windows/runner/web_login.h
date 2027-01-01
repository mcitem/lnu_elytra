#pragma once

#include <flutter/binary_messenger.h>
#include <memory>

class WebLogin;
std::shared_ptr<WebLogin> RegisterWebLogin(flutter::BinaryMessenger* messenger);
