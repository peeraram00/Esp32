enum PinCategory {
  adc1In,
  gpioIn,
  gpioOut,
  flashLocked,
  psramLocked,
  system,
  spare,
}

class Esp32PinSpec {
  const Esp32PinSpec({
    required this.gpio,
    required this.hwName,
    required this.netLabel,
    required this.category,
  });

  final int gpio;
  final String hwName;
  final String netLabel;
  final PinCategory category;

  bool get isLocked =>
      category == PinCategory.flashLocked || category == PinCategory.psramLocked;
}

/// Complete real ESP32-S3-WROOM-1-N16R8 GPIO map (GPIO0..GPIO48).
/// GPIO26..32 = Internal 16MB SPI Flash; GPIO33..37 = Internal 8MB Octal (OPI) PSRAM.
const List<Esp32PinSpec> kEsp32S3N16R8Pins = <Esp32PinSpec>[
  Esp32PinSpec(gpio: 0, hwName: 'GPIO0 / BOOT', netLabel: 'STRAPPING_BOOT', category: PinCategory.system),
  Esp32PinSpec(gpio: 1, hwName: 'ADC1_CH0', netLabel: 'ZMPT_PHASE_R', category: PinCategory.adc1In),
  Esp32PinSpec(gpio: 2, hwName: 'ADC1_CH1', netLabel: 'ZMPT_PHASE_Y', category: PinCategory.adc1In),
  Esp32PinSpec(gpio: 3, hwName: 'ADC1_CH2', netLabel: 'ZMPT_PHASE_B', category: PinCategory.adc1In),
  Esp32PinSpec(gpio: 4, hwName: 'ADC1_CH3', netLabel: 'CT_MOTOR_AMPS', category: PinCategory.adc1In),
  Esp32PinSpec(gpio: 5, hwName: 'ADC1_CH4', netLabel: 'WATER_PSI_ADC', category: PinCategory.adc1In),
  Esp32PinSpec(gpio: 6, hwName: 'ADC1_CH5', netLabel: 'NTC_MUX_SIG', category: PinCategory.adc1In),
  Esp32PinSpec(gpio: 7, hwName: 'ADC1_CH6', netLabel: 'LIFEPO4_VBAT', category: PinCategory.adc1In),
  Esp32PinSpec(gpio: 8, hwName: 'GPIO8', netLabel: 'LID_SCREW_1', category: PinCategory.gpioIn),
  Esp32PinSpec(gpio: 9, hwName: 'GPIO9', netLabel: 'LID_SCREW_2', category: PinCategory.gpioIn),
  Esp32PinSpec(gpio: 10, hwName: 'GPIO10', netLabel: 'LID_SCREW_3', category: PinCategory.gpioIn),
  Esp32PinSpec(gpio: 11, hwName: 'GPIO11', netLabel: 'LID_SCREW_4', category: PinCategory.gpioIn),
  Esp32PinSpec(gpio: 12, hwName: 'GPIO12', netLabel: 'COPPER_MESH', category: PinCategory.gpioIn),
  Esp32PinSpec(gpio: 13, hwName: 'GPIO13', netLabel: 'SUB_CABLE_OK', category: PinCategory.gpioIn),
  Esp32PinSpec(gpio: 14, hwName: 'GPIO14', netLabel: 'MAIN_ISOLATOR', category: PinCategory.gpioIn),
  Esp32PinSpec(gpio: 15, hwName: 'GPIO15', netLabel: 'FUSE_R_SENSE', category: PinCategory.gpioIn),
  Esp32PinSpec(gpio: 16, hwName: 'GPIO16', netLabel: 'FUSE_Y_SENSE', category: PinCategory.gpioIn),
  Esp32PinSpec(gpio: 17, hwName: 'GPIO17', netLabel: 'FUSE_B_SENSE', category: PinCategory.gpioIn),
  Esp32PinSpec(gpio: 18, hwName: 'GPIO18', netLabel: 'HW_ESTOP_BTN', category: PinCategory.gpioIn),
  Esp32PinSpec(gpio: 19, hwName: 'USB_D-', netLabel: 'USB_OTG_DM', category: PinCategory.system),
  Esp32PinSpec(gpio: 20, hwName: 'USB_D+', netLabel: 'USB_OTG_DP', category: PinCategory.system),
  Esp32PinSpec(gpio: 21, hwName: 'GPIO21', netLabel: 'RELAY_COIL_OUT', category: PinCategory.gpioOut),
  Esp32PinSpec(gpio: 26, hwName: 'SPICS1', netLabel: 'FLASH_16MB', category: PinCategory.flashLocked),
  Esp32PinSpec(gpio: 27, hwName: 'SPIHD', netLabel: 'FLASH_16MB', category: PinCategory.flashLocked),
  Esp32PinSpec(gpio: 28, hwName: 'SPIWP', netLabel: 'FLASH_16MB', category: PinCategory.flashLocked),
  Esp32PinSpec(gpio: 29, hwName: 'SPICS0', netLabel: 'FLASH_16MB', category: PinCategory.flashLocked),
  Esp32PinSpec(gpio: 30, hwName: 'SPICLK', netLabel: 'FLASH_16MB', category: PinCategory.flashLocked),
  Esp32PinSpec(gpio: 31, hwName: 'SPIQ', netLabel: 'FLASH_16MB', category: PinCategory.flashLocked),
  Esp32PinSpec(gpio: 32, hwName: 'SPID', netLabel: 'FLASH_16MB', category: PinCategory.flashLocked),
  Esp32PinSpec(gpio: 33, hwName: 'SPIIO4', netLabel: 'OPI_PSRAM_8MB', category: PinCategory.psramLocked),
  Esp32PinSpec(gpio: 34, hwName: 'SPIIO5', netLabel: 'OPI_PSRAM_8MB', category: PinCategory.psramLocked),
  Esp32PinSpec(gpio: 35, hwName: 'SPIIO6', netLabel: 'OPI_PSRAM_8MB', category: PinCategory.psramLocked),
  Esp32PinSpec(gpio: 36, hwName: 'SPIIO7', netLabel: 'OPI_PSRAM_8MB', category: PinCategory.psramLocked),
  Esp32PinSpec(gpio: 37, hwName: 'SPIDQS', netLabel: 'OPI_PSRAM_8MB', category: PinCategory.psramLocked),
  Esp32PinSpec(gpio: 38, hwName: 'GPIO38', netLabel: 'FAULT_LOCK_LED', category: PinCategory.gpioOut),
  Esp32PinSpec(gpio: 39, hwName: 'GPIO39', netLabel: 'NTC_MUX_S0', category: PinCategory.gpioOut),
  Esp32PinSpec(gpio: 40, hwName: 'GPIO40', netLabel: 'NTC_MUX_S1', category: PinCategory.gpioOut),
  Esp32PinSpec(gpio: 41, hwName: 'GPIO41', netLabel: 'NTC_MUX_S2', category: PinCategory.gpioOut),
  Esp32PinSpec(gpio: 42, hwName: 'GPIO42', netLabel: 'NTC_MUX_S3', category: PinCategory.gpioOut),
  Esp32PinSpec(gpio: 43, hwName: 'U0TXD', netLabel: 'UART0_SERIAL_TX', category: PinCategory.system),
  Esp32PinSpec(gpio: 44, hwName: 'U0RXD', netLabel: 'UART0_SERIAL_RX', category: PinCategory.system),
  Esp32PinSpec(gpio: 45, hwName: 'GPIO45', netLabel: 'SPARE_IO45', category: PinCategory.spare),
  Esp32PinSpec(gpio: 46, hwName: 'GPIO46', netLabel: 'SPARE_IO46', category: PinCategory.spare),
  Esp32PinSpec(gpio: 47, hwName: 'GPIO47', netLabel: 'LORA_DIO1_IRQ', category: PinCategory.spare),
  Esp32PinSpec(gpio: 48, hwName: 'RGB_LED', netLabel: 'NEOPIXEL_STATUS', category: PinCategory.gpioOut),
];
