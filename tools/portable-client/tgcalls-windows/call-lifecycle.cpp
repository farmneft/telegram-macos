#include <array>
#include <chrono>
#include <future>
#include <iostream>
#include <memory>
#include <utility>

#include "api/environment/environment_factory.h"
#include "modules/audio_device/include/audio_device_factory.h"
#include "rtc_base/win/scoped_com_initializer.h"
#include "tgcalls/Instance.h"
#include "tgcalls/v2/InstanceV2Impl.h"

int main() {
    if (!tgcalls::Register<tgcalls::InstanceV2Impl>()) {
        std::cerr << "Could not register the call implementation\n";
        return 1;
    }
    const auto versions = tgcalls::InstanceV2Impl::GetVersions();
    if (versions.empty()) {
        std::cerr << "No call protocol version registered\n";
        return 1;
    }

    auto audio = std::make_shared<std::promise<bool>>();
    auto audio_ready = audio->get_future();
    // Fixture key for a local instance with no remote endpoints.
    using Key = std::array<uint8_t, tgcalls::EncryptionKey::kSize>;
    tgcalls::Descriptor descriptor{
        .version = versions.front(),
        .config = {.initializationTimeout = 30, .receiveTimeout = 30, .customParameters = "{}"},
        .encryptionKey = tgcalls::EncryptionKey(std::make_shared<Key>(), true),
        .stateUpdated = [](tgcalls::State) {},
        .signalBarsUpdated = [](int) {},
        .audioLevelUpdated = [](float) {},
        .remoteBatteryLevelIsLowUpdated = [](bool) {},
        .remoteMediaStateUpdated = [](tgcalls::AudioState, tgcalls::VideoState) {},
        .remotePrefferedAspectRatioUpdated = [](float) {},
        .signalingDataEmitted = [](const std::vector<uint8_t>&) {},
        .createAudioDeviceModule = [audio](webrtc::TaskQueueFactory*) {
            thread_local webrtc::ScopedCOMInitializer com(webrtc::ScopedCOMInitializer::kMTA);
            auto device = com.Succeeded() ? webrtc::CreateWindowsCoreAudioAudioDeviceModule(webrtc::CreateEnvironment()) : nullptr;
            audio->set_value(static_cast<bool>(device));
            return device;
        },
    };
    auto instance = tgcalls::Meta::Create(versions.front(), std::move(descriptor));
    if (!instance) {
        std::cerr << "Could not create the call instance\n";
        return 1;
    }
    using namespace std::chrono_literals;
    const bool created_audio = audio_ready.wait_for(15s) == std::future_status::ready && audio_ready.get();
    auto stop = std::make_shared<std::promise<void>>();
    auto stopped = stop->get_future();
    instance->stop([stop](tgcalls::FinalState) { stop->set_value(); });
    if (stopped.wait_for(15s) != std::future_status::ready) {
        std::cerr << "Call instance did not stop\n";
        return 1;
    }
    instance.reset();
    if (!created_audio) {
        std::cerr << "Could not construct the Windows Core Audio module\n";
        return 1;
    }
    std::cout << "Created and destroyed a call instance using Windows Core Audio\n";
}
