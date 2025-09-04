//
//  Beacon.swift
//  ABMateDemo
//
//  Created by Bluetrum.
//

import Foundation
import CoreBluetooth
import DeviceManager

// MARK: - 广播纸店取值便利方法
public extension Dictionary where Key == String, Value == Any {
    
    /// Returns the value under the Complete or Shortened Local Name
    /// from the advertising packet, or `nil` if such doesn't exist.
    var localName: String? {
        return self[CBAdvertisementDataLocalNameKey] as? String
    }
    
    var manufacturerData: Data? {
        guard let manufacturerData = self[CBAdvertisementDataManufacturerDataKey] as? Data else {
            return nil
        }
        return manufacturerData
    }
    
    // MARK: - 从广播字典获取指定公司ID的厂商数据
    func manufacturerData(companyId: UInt16) -> Data? {
        guard let data = self[CBAdvertisementDataManufacturerDataKey] as? Data else {
            return nil
        }
        return data.manufacturerData(companyId: companyId)
    }
}

extension CBUUID {
    /// Converts the CBUUID to foundation UUID.
    var uuid: UUID {
        return data.withUnsafeBytes { UUID(uuid: $0.load(as: uuid_t.self)) }
    }
}

extension Data {
    // MARK: - 因为前两位不是公司ID，所以要跳过前两位
    func manufacturerData(companyId: UInt16) -> Data? {
        guard self.count >= 2, companyId == self.read() else {
            return nil
        }
        if self.count == 2 {
            return Data()
        }
        return self.subdata(in: 2..<self.count)
    }
}
