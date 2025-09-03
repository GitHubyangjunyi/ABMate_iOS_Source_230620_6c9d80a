//
//  BluetoothManager.swift
//  ABMate
//
//  Created by Bluetrum on 2022/2/17.
//

import Foundation
import CoreBluetooth
import Utils

@objc public protocol BluetoothDelegate : NSObjectProtocol {
    
    @objc optional func didUpdateState(_ state: CBManagerState)
    
    @objc optional func didStopScanning()
    
    @objc optional func didDiscoverPeripheral(_ peripheral: CBPeripheral, advertisementData: [String : Any], RSSI: NSNumber)
    
    @objc optional func didConnectedPeripheral(_ connectedPeripheral: CBPeripheral)
    
    @objc optional func failToConnectPeripheral(_ peripheral: CBPeripheral, error: Error?)
    
    @objc optional func didDisconnectPeripheral(_ peripheral: CBPeripheral, error: Error?)
    
    @objc optional func connectionEventDidOccur(_ event: CBConnectionEvent, for peripheral: CBPeripheral)
}

// MARK: - iOS蓝牙推荐使用单例，所以蓝牙管理不整合到库中
public class BluetoothManager: NSObject {
    
    let SCAN_TIMEOUT: TimeInterval = 30
    
    weak var logger = DefaultLogger.shared
    
    public static let shared = BluetoothManager()
    
    public weak var delegate: BluetoothDelegate?
    
    private var isOpened: Bool = false
    private var peripheral: CBPeripheral?
    private var centralManager: CBCentralManager
    
    private override init() {
        centralManager = CBCentralManager()
        super.init()
        centralManager.delegate = self
    }
    
    // MARK: - 公共API
    public func startScanning() {
        centralManager.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey : true])
    }
    
    @objc public func stopScanning() {
        centralManager.stopScan()
        delegate?.didStopScanning?()
    }
    
    public func registerForConnectionEvents(options: [CBConnectionEventMatchingOption : Any]? = nil) {
        centralManager.registerForConnectionEvents(options: options)
    }
    
    // MARK: - 发起新的设备连接(如果有旧设备则断开)
    public func connect(_ peripheral: CBPeripheral, options: [String : Any]? = nil) {
        if self.peripheral != nil {
            centralManager.cancelPeripheralConnection(self.peripheral!)
        }
        
        self.peripheral = peripheral

        if centralManager.state == .poweredOn && peripheral.state == .disconnected {
            centralManager.connect(peripheral, options: options)
        }
        isOpened = true
    }
    
    public func disconnect(_ peripheral: CBPeripheral) {
        guard let peripheral = self.peripheral else {
            return
        }

        if peripheral.state == .connected || peripheral.state == .connecting {
            centralManager.cancelPeripheralConnection(peripheral)
        }
        self.peripheral = nil
        isOpened = false
    }
}

extension BluetoothManager: CBCentralManagerDelegate {
    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        logger?.i(.bluetoothManager, "Central Manager state changed to \(central.state)")
        delegate?.didUpdateState?(central.state)
    }
    
    public func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String : Any], rssi RSSI: NSNumber) {
        delegate?.didDiscoverPeripheral?(peripheral, advertisementData: advertisementData, RSSI: RSSI)
    }
    
    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        delegate?.didConnectedPeripheral?(peripheral)
    }
    
    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        if let error = error {
            logger?.w(.bluetoothManager, error)
        } else {
            logger?.d(.bluetoothManager, "Device is disconnected")
        }
        delegate?.failToConnectPeripheral?(peripheral, error: error)
    }
    
    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        delegate?.didDisconnectPeripheral?(peripheral, error: error)
    }
    
    public func centralManager(_ central: CBCentralManager, connectionEventDidOccur event: CBConnectionEvent, for peripheral: CBPeripheral) {
        delegate?.connectionEventDidOccur?(event, for: peripheral)
    }
}
