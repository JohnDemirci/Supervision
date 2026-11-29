//
//  ParentFeature.swift
//  Supervision
//
//  Created by John Demirci on 4/20/26.
//

@MainActor
public protocol ParentFeaturesProtocol: Sendable {
    associatedtype Actions

    var id: ReferenceIdentifier { get }
    
    func send(_ actions: Actions)
}

@MainActor
private protocol LiveParentInstances {
    var instanceIDs: [ObjectIdentifier] { get }
}

private struct CompositionCacheKey: Hashable {
    enum Parents: Hashable {
        case instances([ObjectIdentifier])
        case custom(ReferenceIdentifier)
    }

    let composition: ObjectIdentifier
    let parents: Parents
}

extension Composed {
    func makeContainerCacheID() -> ReferenceIdentifier {
        let parentKey: CompositionCacheKey.Parents
        if let liveParents = parents as? any LiveParentInstances {
            parentKey = .instances(liveParents.instanceIDs)
        } else {
            parentKey = .custom(parents.id)
        }
        return ReferenceIdentifier(id: CompositionCacheKey(
            composition: ObjectIdentifier(Self.self),
            parents: parentKey
        ))
    }
}

public struct ParentFeatures<each Blueprint: FeatureBlueprint>: ParentFeaturesProtocol, Sendable {
    public typealias Actions = (repeat ((each Blueprint).Action?))

    @usableFromInline
    let features: (repeat Feature<each Blueprint>)

    /// Groups live parent features for a specific composition type.
    ///
    /// The supplied composition type participates in the public parent pack ID.
    /// Containers cache compositions by their actual type and ordered live parents.
    ///
    /// - Parameters:
    ///   - features: The parent features, ordered to match the blueprint pack.
    ///   - composedBy: The composition type that owns this parent pack.
    public init<C: Composed>(
        features: repeat Feature<each Blueprint>,
        composedBy: C.Type = C.self
    ) {
        self.features = (repeat each features)
        
        var ids: [ReferenceIdentifier] = []
        for feature in repeat each features {
            ids.append(feature.id)
        }
        ids.append(ReferenceIdentifier(id: ObjectIdentifier(composedBy)))
        
        self.id = ReferenceIdentifier(ids)
    }
    
    public let id: ReferenceIdentifier

    public func withFeatures<Result>(
        _ body: (repeat Feature<each Blueprint>) -> Result
    ) -> Result {
        body(repeat each features)
    }

    public func send(_ actions: Actions) {
        repeat route((each actions), to: (each features))
    }

    private func route<F: FeatureBlueprint>(
        _ action: F.Action?,
        to feature: Feature<F>
    ) {
        guard let action else { return }
        feature.send(action)
    }
}

extension ParentFeatures: LiveParentInstances {
    fileprivate var instanceIDs: [ObjectIdentifier] {
        var ids: [ObjectIdentifier] = []
        for feature in repeat each features {
            ids.append(ObjectIdentifier(feature))
        }
        return ids
    }
}
