//
//  HomeViewController.swift
//  ABMate
//
//  Created by Bluetrum on 2022/2/15.
//

import UIKit
import SnapKit
import RxSwift
import DeviceManager

class HomeViewController: UIViewController {
    
    private let disposeBag = DisposeBag()
    
    private var powerUI: PowerUI!
    private var noDeviceImageView: NoManagedDeviceView!
    
    private let viewModel = SharedViewModel.shared

    override func viewDidLoad() {
        super.viewDidLoad()
        
        view.backgroundColor = .white
        navigationItem.leftBarButtonItem = UIBarButtonItem(image: UIImage(named: "items"), style: .plain, target: self, action: #selector(openDeviceInfoView))
        
        // 连接上的设备的电量视图
        powerUI = .init()
        powerUI.leftSideImage = UIImage(named: "earbuds_left")
        powerUI.rightSideImage = UIImage(named: "earbuds_right")
        powerUI.caseImage = UIImage(named: "earbuds_case")
        view.addSubview(powerUI)
        powerUI.snp.makeConstraints { make in
            make.top.left.right.equalTo(view.safeAreaLayoutGuide).inset(8)
        }
        
        noDeviceImageView = NoManagedDeviceView()
        view.addSubview(noDeviceImageView)
        noDeviceImageView.snp.makeConstraints { make in
            make.edges.equalTo(powerUI)
        }
        
        // MARK: - 如果有活跃连接设备让右边扫描按钮变成断开连接按钮
        viewModel.activeDevice.subscribeOnNext { [unowned self] in
            if let _ = $0 {
                self.showDisconnectButton()
                navigationItem.leftBarButtonItem?.isEnabled = true
            } else {
                self.showScanButton()
                navigationItem.leftBarButtonItem?.isEnabled = false
            }
        }.disposed(by: disposeBag)
        
        viewModel.devicePower.subscribeOnNext { [unowned self] in
            if let devicePower = $0 {
                self.powerUI.leftBatteryLevel = devicePower.leftSidePower?.powerLevel
                self.powerUI.rightBatteryLevel = devicePower.rightSidePower?.powerLevel
                self.powerUI.caseBatteryLevel = devicePower.casePower?.powerLevel
                // Show connected device
                noDeviceImageView.isHidden = true
                powerUI.alpha = 0
                powerUI.isHidden = false
                UIView.animate(withDuration: 0.5) {
                    self.powerUI.alpha = 1
                }
            } else {
                self.powerUI.leftBatteryLevel = nil
                self.powerUI.rightBatteryLevel = nil
                self.powerUI.caseBatteryLevel = nil
                powerUI.isHidden = true
                noDeviceImageView.isHidden = false
            }
        }.disposed(by: disposeBag)
    }
    
    // MARK: - 跳转到设备信息页面
    @objc private func openDeviceInfoView() {
        let vc = DeviceViewController()
        navigationController?.pushViewController(vc, animated: true)
    }
    
    // MARK: - 如果有连接上设备导航栏右边的按钮将变化
    private func showScanButton() {
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "device_scan".localized, style: .plain, target: self, action: #selector(tapScanButton))
    }
    
    private func showDisconnectButton() {
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "device_disconnect".localized, style: .plain, target: self, action: #selector(tapDisconnectButton))
    }
    
    @objc private func tapScanButton() {
        let vc = ScanDeviceViewController()
        vc.delegate = connectDevice
        if let nc = navigationController {
            nc.pushViewController(vc, animated: true)
        } else {
            let navC = UINavigationController(rootViewController: vc)
            present(navC, animated: true, completion: nil)
        }
    }
    
    private func connectDevice(_ device: ABDevice) {
        self.viewModel.connect(device)
    }
    
    @objc private func tapDisconnectButton() {
        viewModel.disconnect()
    }
}
