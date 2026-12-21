// fake-autopilot - MAVLink HIL test double for the px4_hitl_gz bundle.
//
// Sends HIL_ACTUATOR_CONTROLS to a mavlink_hub UDP endpoint at a fixed rate and
// counts the HIL_SENSOR and HIL_GPS messages arriving back from that hub. It is
// a test stimulus, not a controller: the commanded value is fixed by the command
// line and is never derived from the received sensors.

#include <byte_transport/Registry.h>
#include <mavlink/common/mavlink.h>
#include <mavlink_endpoint/MavlinkEndpoint.h>
#include <udp_byte_transport/UdpByteTransportDefinition.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <csignal>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <memory>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>

namespace
{
  using pendarlab::lib::comm::MavlinkEndpoint;
  using pendarlab::lib::comm::MavlinkEndpointPacket;
  using pendarlab::lib::comm::UdpByteTransportDefinition;
  using pendarlab::lib::comm::byte_transport::Registry;

  /// Fixed autopilot identity so a hub-side presence report is unambiguous.
  constexpr std::uint8_t kSystemId = 1;
  constexpr std::uint8_t kComponentId = 1;
  /// MAV_MODE_FLAG_SAFETY_ARMED: read back by anyone decoding a sample frame.
  constexpr std::uint8_t kMode = MAV_MODE_FLAG_SAFETY_ARMED;

  constexpr unsigned int kDefaultSendRateHz = 50;
  constexpr double kDefaultValue = 0.0;
  constexpr unsigned int kDefaultLocalPort = 14540;
  constexpr unsigned int kDefaultRemotePort = 14550;
  constexpr const char* kDefaultRemoteAddress = "127.0.0.1";
  constexpr double kDefaultReportIntervalSeconds = 1.0;
  /// Keeps the listening thread's read() interruptible, so shutdown does not
  /// wait for a datagram that never arrives.
  constexpr unsigned int kLinkReadTimeoutMs = 100;

  constexpr unsigned int kMaxChannel = 15;
  constexpr unsigned int kNumChannels = 16;
  constexpr unsigned int kMaxSendRateHz = 1000;

  volatile std::sig_atomic_t g_stop_requested = 0;

  void onStopSignal(int)
  {
    g_stop_requested = 1;
  }

  struct Options {
    std::vector<unsigned int> channels;
    double value = kDefaultValue;
    unsigned int rate_hz = kDefaultSendRateHz;
    unsigned int local_port = kDefaultLocalPort;
    unsigned int remote_port = kDefaultRemotePort;
    std::string remote_address = kDefaultRemoteAddress;
    double report_interval_seconds = kDefaultReportIntervalSeconds;
  };

  /// Reads a decimal unsigned integer, rejecting anything that is not one.
  unsigned int parseUnsigned(const std::string& option, const std::string& text)
  {
    std::size_t consumed = 0;
    long value = 0;
    try {
      value = std::stol(text, &consumed);
    } catch (const std::exception&) {
      throw std::runtime_error("'" + option + "' expects a number, got '" + text + "'");
    }
    if (consumed != text.size() || value < 0) {
      throw std::runtime_error("'" + option + "' expects a non-negative number, got '" + text + "'");
    }
    return static_cast<unsigned int>(value);
  }

  unsigned int parsePort(const std::string& option, const std::string& text)
  {
    unsigned int value = parseUnsigned(option, text);
    if (value < 1 || value > 65535) {
      throw std::runtime_error("'" + option + "' expects a port in 1..65535, got '" + text + "'");
    }
    return value;
  }

  double parseDouble(const std::string& option, const std::string& text)
  {
    std::size_t consumed = 0;
    double value = 0.0;
    try {
      value = std::stod(text, &consumed);
    } catch (const std::exception&) {
      throw std::runtime_error("'" + option + "' expects a number, got '" + text + "'");
    }
    if (consumed != text.size()) {
      throw std::runtime_error("'" + option + "' expects a number, got '" + text + "'");
    }
    return value;
  }

  void printHelp()
  {
    std::printf(
        "fake-autopilot - MAVLink HIL test double for the px4_hitl_gz bundle\n"
        "\n"
        "Sends HIL_ACTUATOR_CONTROLS to a mavlink_hub UDP endpoint at a fixed rate and\n"
        "counts the HIL_SENSOR and HIL_GPS messages arriving back from that hub. It is a\n"
        "test stimulus, not a controller: the commanded value comes from the command line\n"
        "and is never derived from the received sensors.\n"
        "\n"
        "USAGE\n"
        "  fake-autopilot [options]\n"
        "\n"
        "OPTIONS\n"
        "  --channel <n>          Actuator channel to command, 0..15. Repeat the option to\n"
        "                         command several channels. Default: channels 0 1 2 3 (the\n"
        "                         multicopter case).\n"
        "  --value <v>            Normalised command value, 0.0..1.0, written to every\n"
        "                         commanded channel. Default: 0.0 (commanded channels idle).\n"
        "  --rate <hz>            HIL_ACTUATOR_CONTROLS send rate, 1..1000 Hz. Default: 50.\n"
        "  --local-port <port>    UDP port this program binds. Default: 14540.\n"
        "  --remote-address <ip>  Address of the hub's UDP endpoint. Default: 127.0.0.1.\n"
        "  --remote-port <port>   UDP port the hub's endpoint binds. Default: 14550.\n"
        "  --report-interval <s>  Seconds between counter report lines, > 0. Default: 1.0.\n"
        "  -h, --help             Print this help and exit.\n"
        "\n"
        "PORT CONVENTION\n"
        "  udp_byte_transport is a connected socket: it binds local_port and only accepts\n"
        "  datagrams from remote_address:remote_port. The hub therefore binds the port this\n"
        "  program sends to (--remote-port), and this program binds the port the hub sends\n"
        "  to (--local-port). The defaults match the px4_hitl_gz bundle's user-plan/udp.json\n"
        "  (hub local_port 14550 -> 127.0.0.1:14540), so this program binds 14540 and sends\n"
        "  to 14550. The two ports must differ when the hub is on 127.0.0.1; that pair is\n"
        "  rejected at startup.\n"
        "\n"
        "MESSAGES\n"
        "  HIL_ACTUATOR_CONTROLS is sent as MAVLink 2 with SYS_ID/COMP_ID 1/1 and carries\n"
        "  microseconds since program start, a 16-element controls array holding --value in\n"
        "  the commanded channels and 0 elsewhere, mode = MAV_MODE_FLAG_SAFETY_ARMED, and\n"
        "  flags = 0. Only HIL_SENSOR and HIL_GPS are counted on receive; every other\n"
        "  message is ignored.\n"
        "\n"
        "COUNTERS\n"
        "  Once per --report-interval one line reports the three rates, never one line per\n"
        "  message:\n"
        "\n"
        "    t=    3.0s  rx HIL_SENSOR   250.0 Hz  rx HIL_GPS    10.0 Hz  tx HIL_ACTUATOR_CONTROLS    50.0 Hz\n"
        "\n"
        "  On exit the three totals are printed with their average rates over the run.\n"
        "\n"
        "BUILD\n"
        "  Build out of tree against a px4_hitl_gz install prefix (a prefix that still\n"
        "  carries headers and lib/cmake, not <prefix>/package/px4_hitl_gz):\n"
        "\n"
        "    cmake -S test/px4_hitl_gz/fake-autopilot -B <build-dir> -DCMAKE_PREFIX_PATH=<prefix>\n"
        "    cmake --build <build-dir>\n"
        "    LD_LIBRARY_PATH=<prefix>/lib <build-dir>/fake-autopilot\n"
        "\n"
        "EXIT CODES\n"
        "  0  stopped by SIGINT/SIGTERM.\n"
        "  1  invalid arguments, colliding ports, or a failed connection.\n");
  }

  /// Parses argv into @p options. Returns true when the caller asked for --help.
  bool parseArguments(int argc, char** argv, Options& options)
  {
    bool channel_given = false;
    for (int i = 1; i < argc; ++i) {
      const std::string arg = argv[i];
      const auto value_of = [&](const std::string& option) -> std::string {
        if (i + 1 >= argc) {
          throw std::runtime_error("'" + option + "' needs a value");
        }
        return argv[++i];
      };

      if (arg == "-h" || arg == "--help") {
        return true;
      } else if (arg == "--channel") {
        const unsigned int channel = parseUnsigned(arg, value_of(arg));
        if (channel > kMaxChannel) {
          throw std::runtime_error("'--channel' expects a channel in 0..15, got '" + std::to_string(channel) + "'");
        }
        if (std::find(options.channels.begin(), options.channels.end(), channel) != options.channels.end()) {
          throw std::runtime_error("'--channel " + std::to_string(channel) + "' was given more than once");
        }
        options.channels.push_back(channel);
        channel_given = true;
      } else if (arg == "--value") {
        options.value = parseDouble(arg, value_of(arg));
        if (!(options.value >= 0.0 && options.value <= 1.0)) {
          throw std::runtime_error("'--value' expects a normalised value in 0.0..1.0, got '" + std::to_string(options.value) + "'");
        }
      } else if (arg == "--rate") {
        options.rate_hz = parseUnsigned(arg, value_of(arg));
        if (options.rate_hz < 1 || options.rate_hz > kMaxSendRateHz) {
          throw std::runtime_error("'--rate' expects a rate in 1.." + std::to_string(kMaxSendRateHz) + " Hz, got '" +
                                   std::to_string(options.rate_hz) + "'");
        }
      } else if (arg == "--local-port") {
        options.local_port = parsePort(arg, value_of(arg));
      } else if (arg == "--remote-port") {
        options.remote_port = parsePort(arg, value_of(arg));
      } else if (arg == "--remote-address") {
        const std::string address = value_of(arg);
        if (address.empty()) {
          throw std::runtime_error("'--remote-address' needs a non-empty address");
        }
        options.remote_address = address;
      } else if (arg == "--report-interval") {
        options.report_interval_seconds = parseDouble(arg, value_of(arg));
        if (!(options.report_interval_seconds > 0.0)) {
          throw std::runtime_error("'--report-interval' expects a positive number of seconds, got '" +
                                   std::to_string(options.report_interval_seconds) + "'");
        }
      } else {
        throw std::runtime_error("unknown option '" + arg + "'");
      }
    }

    if (!channel_given) {
      options.channels = { 0, 1, 2, 3 };
    }
    if (options.local_port == options.remote_port && options.remote_address == kDefaultRemoteAddress) {
      throw std::runtime_error("'--local-port' and '--remote-port' must differ when the hub is on " +
                               options.remote_address + ": a connected UDP socket cannot talk to itself");
    }
    return false;
  }

  double secondsBetween(std::chrono::steady_clock::time_point from, std::chrono::steady_clock::time_point to)
  {
    return std::chrono::duration<double>(to - from).count();
  }

  std::string channelList(const std::vector<unsigned int>& channels)
  {
    std::string list;
    for (std::size_t i = 0; i < channels.size(); ++i) {
      list += (i == 0 ? "" : " ");
      list += std::to_string(channels[i]);
    }
    return list;
  }
} // namespace

int main(int argc, char** argv)
{
  Options options;
  try {
    if (parseArguments(argc, argv, options)) {
      printHelp();
      return EXIT_SUCCESS;
    }
  } catch (const std::exception& error) {
    std::fprintf(stderr, "fake-autopilot: %s\nTry 'fake-autopilot --help' for usage.\n", error.what());
    return EXIT_FAILURE;
  }

  std::printf("fake-autopilot: udp bind %s:%u -> %u, channels [%s] value %.2f at %u Hz, sysid/compid %u/%u\n",
              options.remote_address.c_str(),
              options.local_port,
              options.remote_port,
              channelList(options.channels).c_str(),
              options.value,
              options.rate_hz,
              static_cast<unsigned int>(kSystemId),
              static_cast<unsigned int>(kComponentId));

  // The registry and the user access must outlive the endpoint that reads them.
  Registry registry;
  UdpByteTransportDefinition udp_definition;
  if (!registry.addTransportDefinition("udp", udp_definition)) {
    std::fprintf(stderr, "fake-autopilot: failed to register the udp transport definition\n");
    return EXIT_FAILURE;
  }
  auto user = registry.createUser();
  auto endpoint = MavlinkEndpoint::create(*user);

  std::atomic<std::uint64_t> hil_sensor_received{ 0 };
  std::atomic<std::uint64_t> hil_gps_received{ 0 };
  // The listener runs on the endpoint's own thread: keep it cheap and lock-free.
  auto listener = endpoint->createListener([&](const MavlinkEndpointPacket& packet) {
    switch (packet.msg.msgid) {
    case MAVLINK_MSG_ID_HIL_SENSOR:
      hil_sensor_received.fetch_add(1, std::memory_order_relaxed);
      break;
    case MAVLINK_MSG_ID_HIL_GPS:
      hil_gps_received.fetch_add(1, std::memory_order_relaxed);
      break;
    default:
      break;
    }
  });

  const bool connected = endpoint->connect("udp",
                                           {
                                               { "local_port", std::to_string(options.local_port) },
                                               { "remote_address", options.remote_address },
                                               { "remote_port", std::to_string(options.remote_port) },
                                               { "read_timeout_ms", std::to_string(kLinkReadTimeoutMs) },
                                           });
  if (!connected) {
    std::fprintf(stderr,
                 "fake-autopilot: could not connect udp %s:%u -> %u (is the port already in use?)\n",
                 options.remote_address.c_str(),
                 options.local_port,
                 options.remote_port);
    return EXIT_FAILURE;
  }

  std::signal(SIGINT, onStopSignal);
  std::signal(SIGTERM, onStopSignal);

  std::printf("fake-autopilot: connected, sending HIL_ACTUATOR_CONTROLS at %u Hz - press Ctrl-C to stop\n",
              options.rate_hz);

  const auto started = std::chrono::steady_clock::now();
  const auto send_period = std::chrono::nanoseconds(1000000000LL / static_cast<long long>(options.rate_hz));
  const auto report_period = std::chrono::duration_cast<std::chrono::steady_clock::duration>(
      std::chrono::duration<double>(options.report_interval_seconds));

  auto next_send = started;
  auto next_report = started + report_period;
  auto last_report = started;
  std::uint64_t sent = 0;
  std::uint64_t reported_sensor = 0;
  std::uint64_t reported_gps = 0;
  std::uint64_t reported_sent = 0;

  float controls[kNumChannels] = { 0.0f };
  // Only the commanded channels carry a value; the rest stay zero by construction,
  // so only the command line decides what this test double emits.
  for (unsigned int channel : options.channels) {
    controls[channel] = static_cast<float>(options.value);
  }

  while (g_stop_requested == 0) {
    std::this_thread::sleep_until(std::min(next_send, next_report));
    if (g_stop_requested != 0) {
      break;
    }
    const auto now = std::chrono::steady_clock::now();

    // Report before sending so an interval counts exactly the slots that fall in
    // it: the frame due at the boundary belongs to the next interval.
    if (now >= next_report) {
      const double interval = secondsBetween(last_report, now);
      const std::uint64_t sensor_total = hil_sensor_received.load(std::memory_order_relaxed);
      const std::uint64_t gps_total = hil_gps_received.load(std::memory_order_relaxed);
      std::printf("t=%7.1fs  rx HIL_SENSOR %7.1f Hz  rx HIL_GPS %7.1f Hz  tx HIL_ACTUATOR_CONTROLS %7.1f Hz\n",
                  secondsBetween(started, now),
                  static_cast<double>(sensor_total - reported_sensor) / interval,
                  static_cast<double>(gps_total - reported_gps) / interval,
                  static_cast<double>(sent - reported_sent) / interval);
      std::fflush(stdout);
      reported_sensor = sensor_total;
      reported_gps = gps_total;
      reported_sent = sent;
      last_report = now;
      next_report += report_period;
      if (next_report <= now) {
        next_report = now + report_period;
      }
    }

    if (now >= next_send) {
      mavlink_message_t message{};
      const auto time_usec = std::chrono::duration_cast<std::chrono::microseconds>(now - started).count();
      mavlink_msg_hil_actuator_controls_pack(kSystemId,
                                             kComponentId,
                                             &message,
                                             static_cast<std::uint64_t>(time_usec),
                                             controls,
                                             kMode,
                                             0);
      if (endpoint->writeMessage(message) > 0) {
        ++sent;
      }
      // Skip slots already missed instead of emitting a burst to catch up.
      next_send += send_period;
      if (next_send <= now) {
        next_send = now + send_period;
      }
    }
  }

  const auto stopped = std::chrono::steady_clock::now();
  const double elapsed = std::max(secondsBetween(started, stopped), 0.000001);
  const auto sensor_total = hil_sensor_received.load(std::memory_order_relaxed);
  const auto gps_total = hil_gps_received.load(std::memory_order_relaxed);
  std::printf("fake-autopilot: stopped after %.1f s\n", elapsed);
  std::printf("  HIL_SENSOR received        : %10llu  (%.1f Hz average)\n",
              static_cast<unsigned long long>(sensor_total),
              static_cast<double>(sensor_total) / elapsed);
  std::printf("  HIL_GPS received           : %10llu  (%.1f Hz average)\n",
              static_cast<unsigned long long>(gps_total),
              static_cast<double>(gps_total) / elapsed);
  std::printf("  HIL_ACTUATOR_CONTROLS sent : %10llu  (%.1f Hz average)\n",
              static_cast<unsigned long long>(sent),
              static_cast<double>(sent) / elapsed);
  return EXIT_SUCCESS;
}
