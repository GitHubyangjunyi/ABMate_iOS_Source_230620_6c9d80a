//
//  ScanDeviceViewController.swift
//  ABMate
//
//  Created by Bluetrum on 2022/2/14.
//

import UIKit
import AVFoundation
import CoreBluetooth
import SnapKit
import RxSwift
import Utils
import DeviceManager
import Toaster

let SCAN_TIMEOUT: TimeInterval = 10

class ScanDeviceViewController: UIViewController {
    
    weak var logger: LoggerDelegate? = DefaultLogger.shared
    
    var delegate: ((ABDevice) -> Void)?
    
    private let viewModel = ScannerViewModel.shared
    private let disposeBag = DisposeBag()
    
    private var tableView: UITableView!
    private var pairingGuideView: UIView!
    
    private var discoveredDevices: [ABDevice] = []
    
    private var refreshControl: UIRefreshControl!
    private var startScanButton: UIBarButtonItem!
    private var stopScanButton: UIBarButtonItem!
    private var scanIndicator: UIActivityIndicatorView!
    private var scanIndicatorItem: UIBarButtonItem!
    private var timeoutLabel: UILabel!
    private var noticeLabel: UILabel!
    
    // MARK: - 目前持有的设备
    private var pairingDevice: ABDevice? = nil
    private let pairingTimeout: TimeInterval = 10
    private var pairingTimeoutHandler: DispatchWorkItem?
    private let pairingTimeoutQueue: DispatchQueue = DispatchQueue(label: "PAIRING_TIMEOUT")
    
    func dealloc() {
        NotificationCenter.default.removeObserver(self, name: UIApplication.willEnterForegroundNotification, object: nil)
        NotificationCenter.default.removeObserver(self, name: UIApplication.didEnterBackgroundNotification, object: nil)
    }
    
    @objc private func exit() {
        if let nc = navigationController {
            nc.popViewController(animated: true)
        } else {
            dismiss(animated: true)
        }
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        view.backgroundColor = .white
        title = "scanner_title".localized
        
        if navigationController == nil {
            let leftButton = UIBarButtonItem(title: "quit".localized, style: .plain, target: self, action: #selector(exit))
            navigationItem.leftBarButtonItem = leftButton
        }
        
        setupTableView()
        setupViews()
        
        // MARK: - 订阅最新扫描到的设备
        viewModel.latestDiscoveredPeripheral.subscribeOnNext { [unowned self] in
            if let device = $0 {
                if let pairingDevice = self.pairingDevice {
                    if pairingDevice.peripheral == device.peripheral, device.isConnected {
                        self.stopScanning()
                        self.pairingTimeoutHandler?.cancel()
                        self.pairingTimeoutHandler = nil
                        self.pairingDevice = nil
                        self.hidePairingGuideView()
                        self.delegate?(device)
                        self.exit()
                    }
                } else {
                    // 如果设备已经连上本机则自动连接
                    if let earbuds = device as? ABEarbuds, earbuds.btAddress == Utils.bluetoothAudioDeviceAddress {
                        self.stopScanning()
                        self.delegate?(device)
                        self.exit()
                        return
                    }
                    
                    // 查找设备是否已经在列表中
                    if let index = self.discoveredDevices.firstIndex(of: device) {
                        // 如果设备已经存在于列表更新状态
                        self.discoveredDevices.replaceSubrange(index...index, with: [device])
                        self.tableView.reloadData()
                    } else {
                        // 如果设备不在列表添加到列表
                        self.discoveredDevices.append(device)
                        self.discoveredDevices.sort {
                            if let rssi1 = $0.rssiPercent, let rssi2 = $1.rssiPercent {
                                return rssi1 > rssi2
                            } else {
                                return false
                            }
                        }
                        let index = self.discoveredDevices.firstIndex(of: device)!
                        self.tableView.insertRows(at: [IndexPath(row: index, section: 0)], with: .fade)
                    }
                }
            }
        }.disposed(by: disposeBag)
        
        setupNotifications()
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        startScanningDeviceIfNeeded()
    }
    
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        stopScanning()
    }
    
    private func setupTableView() {
        tableView = UITableView()
        tableView.backgroundColor = .white
        tableView.dataSource = self
        tableView.delegate = self
        view.addSubview(tableView)
        tableView.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }
        
        refreshControl = UIRefreshControl()
        refreshControl.addTarget(self, action: #selector(startScanningDeviceIfNeeded), for: .valueChanged)
        tableView.refreshControl = refreshControl
    }
    
    private func setupViews() {
        scanIndicator = UIActivityIndicatorView(style: .medium)
        // 如果有navigationController，则放到右上角显示，没有则放在视图中间
        if let _ = navigationController {
            startScanButton = UIBarButtonItem(barButtonSystemItem: .play, target: self, action: #selector(startScanningDeviceIfNeeded))
            stopScanButton = UIBarButtonItem(barButtonSystemItem: .pause, target: self, action: #selector(stopScanning))
            scanIndicatorItem = UIBarButtonItem(customView: scanIndicator)
            navigationItem.rightBarButtonItems = [startScanButton, stopScanButton, scanIndicatorItem]
        } else {
            view.addSubview(scanIndicator)
            scanIndicator.snp.makeConstraints { make in
                make.center.equalToSuperview()
            }
        }
        // 隐藏
        scanIndicator.isHidden = true
        
        timeoutLabel = UILabel()
        timeoutLabel.text = "device_not_found".localized
        timeoutLabel.sizeToFit()
        view.addSubview(timeoutLabel)
        timeoutLabel.snp.makeConstraints { make in
            make.center.equalToSuperview()
        }
        // 隐藏
        timeoutLabel.isHidden = true
        
        noticeLabel = UILabel()
        noticeLabel.text = "no_active_device".localized
        noticeLabel.sizeToFit()
        view.addSubview(noticeLabel)
        noticeLabel.snp.makeConstraints { make in
            make.center.equalToSuperview()
        }
        // 隐藏
        noticeLabel.isHidden = true
        
        // 引导配对视图
        self.pairingGuideView = {
            let coverView = UIView(frame: UIScreen.main.bounds)
            coverView.backgroundColor = .black
            
            let guideLabel = UILabel()
            guideLabel.text = "pairing_guide_description".localized
            guideLabel.textColor = .yellow
            guideLabel.numberOfLines = 0
            guideLabel.sizeToFit()
            coverView.addSubview(guideLabel)
            // layout
            guideLabel.translatesAutoresizingMaskIntoConstraints = false
            let xConstraint = NSLayoutConstraint(item: guideLabel, attribute: .centerX, relatedBy: .equal, toItem: coverView, attribute: .centerX, multiplier: 1.0, constant: 0)
            let yConstraint = NSLayoutConstraint(item: guideLabel, attribute: .centerY, relatedBy: .equal, toItem: coverView, attribute: .centerY, multiplier: 1.0, constant: 0)
            let leadingConstrait = NSLayoutConstraint(item: guideLabel, attribute: .leading, relatedBy: .equal, toItem: coverView, attribute: .leadingMargin, multiplier: 1.0, constant: 0)
            let trailingConstrait = NSLayoutConstraint(item: guideLabel, attribute: .trailing, relatedBy: .equal, toItem: coverView, attribute: .trailingMargin, multiplier: 1.0, constant: 0)
            coverView.addConstraints([xConstraint, yConstraint, leadingConstrait, trailingConstrait])
            
            return coverView
        }()
    }
    
    private func showPairingGuideView() {
        if let keyWindow = UIWindow.key {
            self.pairingGuideView.alpha = 0
            keyWindow.addSubview(self.pairingGuideView)
            UIView.animate(withDuration: 0.5) {
                self.pairingGuideView.alpha = 0.3
            }
        }
    }
    
    private func hidePairingGuideView() {
        UIView.animate(withDuration: 0.5) {
            self.pairingGuideView.alpha = 0
        } completion: { _ in
            self.pairingGuideView.removeFromSuperview()
        }
    }
    
    private func updateUIScanStarted() {
        scanIndicator.startAnimating()
        scanIndicator.isHidden = false
        timeoutLabel.isHidden = true
        noticeLabel.isHidden = true
        
        refreshControl.endRefreshing()
        
        if let _ = navigationController {
            navigationItem.rightBarButtonItems = [stopScanButton, scanIndicatorItem]
        }
    }
    
    private func updateUIScanStopped() {
        scanIndicator.stopAnimating()
        timeoutLabel.isHidden = discoveredDevices.count != 0
        
        if let _ = navigationController {
            navigationItem.rightBarButtonItems = [startScanButton, scanIndicatorItem]
        }

        #if DEBUG
            for device in discoveredDevices {
                logger?.v(.scannerVC, "Device: \(device)")
            }
        #endif
    }
    
    @objc
    private func startScanningDeviceIfNeeded() {
        // Name filtering
//        guard let deviceName = Utils.currentAudioOutputDeviceName,
//              deviceName.hasPrefix(Utils.DEVICE_NAME_PREFIX) else {
//            // 提示需要先连接设备
//            noticeLabel.isHidden = false
//            tableView.isHidden = true
//            scanIndicator.stopAnimating()
//            return
//        }
//        logger?.v(.scannerVC, "AudioOutputPortname: \(deviceName)")
        
        tableView.isHidden = false
        noticeLabel.isHidden = true
        startScanning()
    }
    
    private func startScanning() {
        discoveredDevices.removeAll()
        tableView.reloadData()
        
        viewModel.startScanning()
        
        updateUIScanStarted()
    }
    
    @objc
    private func stopScanning() {
        viewModel.stopScanning()
        updateUIScanStopped()
    }
    
    private func setupNotifications() {
        // Get the default notification center instance.
        let nc = NotificationCenter.default
        
        nc.addObserver(self, selector: #selector(handleRouteChange), name: AVAudioSession.routeChangeNotification, object: nil)
        nc.addObserver(self, selector: #selector(willEnterForeground), name: UIApplication.willEnterForegroundNotification, object: nil)
        nc.addObserver(self, selector: #selector(didEnterBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)
    }
    
    @objc private func handleRouteChange(notification: UIKit.Notification) {
        guard let userInfo = notification.userInfo,
              let reasonValue = userInfo[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: reasonValue) else {
            return
        }
        
        switch reason {
        case .newDeviceAvailable:
            // 如果刚连接的音频设备是当前蓝牙设备，则直接退出（因为BLE已经连接）
            // 如果还没有，则自动开启扫描，扫描程序会判断广播的BLE设备是否是已经连接的音频设备
            if let earbuds = viewModel.activeDevice.value as? ABEarbuds,
               earbuds.btAddress == Utils.bluetoothAudioDeviceAddress {
                DispatchQueue.main.async { self.exit() }
            } else {
                DispatchQueue.main.async { self.startScanningDeviceIfNeeded() }
            }
        default: ()
        }
    }
    
    @objc private func willEnterForeground() {
        if let _ = pairingDevice {
            viewModel.startScanning()
            updateUIScanStarted()
            startPairingTimeout()
        } else {
            startScanningDeviceIfNeeded()
        }
    }
    
    @objc private func didEnterBackground() {
        stopScanning()
        
        // 如果现在在配对过程中，先取消超时，待重新进入App之后再重新计时
        if let pairingTimeoutHandler = pairingTimeoutHandler {
            pairingTimeoutHandler.cancel()
            self.pairingTimeoutHandler = nil
        }
    }
}

private extension ScanDeviceViewController {
    private func getSignalText(from device: ABDevice) -> String? {
        var signalText: String? = nil
        if let rssiPercent = device.rssiPercent {
            if rssiPercent > 65 {
                signalText = "🀡"
            } else if rssiPercent > 45 {
                signalText = "🀟"
            } else if rssiPercent > 28 {
                signalText = "🀝"
            } else if rssiPercent > 10 {
                signalText = "🀛"
            } else {
                signalText = "🀙"
            }
        }
        return signalText
    }
}

// MARK: - 表格数据源
extension ScanDeviceViewController: UITableViewDataSource {
    func numberOfSections(in tableView: UITableView) -> Int {
        return 1
    }
    
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return discoveredDevices.count
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        var cell: UITableViewCell! = tableView.dequeueReusableCell(withIdentifier: "UITableViewCell")
        if cell == nil {
            cell = UITableViewCell(style: .subtitle, reuseIdentifier: "UITableViewCell")
        }
        
        let device = discoveredDevices[indexPath.row]
        
        var title = device.name!
        if let earbuds = device as? ABEarbuds {
            title = "\(title) " + (earbuds.isConnected ? "☑️" : "🔘")
        }
        if let signalText = getSignalText(from: device) {
            cell.accessoryView = {
                let label = UILabel()
                label.text = signalText
                label.sizeToFit()
                return label
            }()
        } else {
            cell.accessoryView = nil
        }
        
        cell.textLabel?.text = title

        // For ABEarbuds
        if let earbuds = device as? ABEarbuds {
            cell.detailTextLabel?.text = "\(earbuds.btAddress)"
        } else {
            // For iOS Bluetooth peripheral
            cell.detailTextLabel?.text = "\(device.peripheral.identifier)"
        }

        return cell!
    }
}

// MARK: - 表格委托回调
extension ScanDeviceViewController: UITableViewDelegate {
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        stopScanning()
        
        let device = self.discoveredDevices[indexPath.row]
        // Only ABEarbuds for now
        if let earbuds = device as? ABEarbuds {
            if earbuds.isConnected {
                // 理论上不会进到这里来，因为连接到本机的会自动连接，未连接到本机的不会添加到设备列表
                self.delegate?(device)
                exit()
            } else {
                if #available(iOS 13.2, *), device.supportCTKD {
                    // 监听连接状态，连接后退出
                    // 使用registerForConnectionEvents（需要把代理接口拉出来）
                    // 或者监听蓝牙音频连接事件（目前使用这种）
                    
                    // 直接连接，下一层会处理CTKD
                    viewModel.sharedDeviceRepo.connect(device)
                } else {
                    startPairingGuide(device: device)
                }
            }
        }
    }
    
    private func startPairingGuide(device: ABDevice) {
        let alertController = UIAlertController(title: "goto_system_settings".localized, message: "pairing_guide_description".localized, preferredStyle: .alert)
        alertController.addAction(UIAlertAction(title: "ok".localized, style: .default, handler: { action in
            self.pairingDevice = device
            self.showPairingGuideView()
            self.startPairingTimeout()
            
            // 跳转到系统设置
            #if DEBUG
                #warning("The use of non-public APIs is not permitted on the App Store.")
                UIApplication.shared.open(URL(string: "App-Prefs:root")!)
            #endif
        }));
        alertController.addAction(UIAlertAction(title: "cancel".localized, style: .cancel))
        present(alertController, animated: true)
    }
    
    private func startPairingTimeout() {
        pairingTimeoutHandler = DispatchWorkItem(block: handlePairingTimeout)
        pairingTimeoutQueue.asyncAfter(deadline: .now() + pairingTimeout, execute: pairingTimeoutHandler!)
    }
    
    private func handlePairingTimeout() {
        pairingTimeoutHandler = nil
        pairingDevice = nil
        
        DispatchQueue.main.async {
            self.stopScanning()
            self.hidePairingGuideView()
            // Toast(text: "pairing_timeout".localized).show()
            let alertController = UIAlertController(title: nil,
                                                    message: "pairing_timeout".localized,
                                                    preferredStyle: .alert)
            alertController.addAction(UIAlertAction(title: "ok".localized, style: .default, handler: { _ in
                // FIXME: 是否需要重新开始扫描呢？
                // self.startScanningDeviceIfNeeded()
            }))
            self.present(alertController, animated: true)
        }
    }
}
