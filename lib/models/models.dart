class Profile {
  final String name;
  final String bio;
  final String avatarCid;
  final String pubkey;
  final int createdAt;
  final String sig;

  const Profile({
    required this.name,
    required this.bio,
    required this.avatarCid,
    required this.pubkey,
    required this.createdAt,
    required this.sig,
  });

  Map<String, dynamic> toJson() => {
    'name': name,
    'bio': bio,
    'avatar_cid': avatarCid,
    'pubkey': pubkey,
    'created_at': createdAt,
    'sig': sig,
  };

  factory Profile.fromJson(Map<String, dynamic> j) => Profile(
    name: j['name'] as String,
    bio: j['bio'] as String? ?? '',
    avatarCid: j['avatar_cid'] as String? ?? '',
    pubkey: j['pubkey'] as String,
    createdAt: j['created_at'] as int,
    sig: j['sig'] as String,
  );
}

class Post {
  final String profileCid;
  final String videoCid;
  final String thumbnailCid;
  final String caption;
  final int timestamp;
  final String? prev;
  final String sig;

  const Post({
    required this.profileCid,
    required this.videoCid,
    required this.thumbnailCid,
    required this.caption,
    required this.timestamp,
    this.prev,
    required this.sig,
  });

  Map<String, dynamic> toJson() => {
    'profile_cid': profileCid,
    'video_cid': videoCid,
    'thumbnail_cid': thumbnailCid,
    'caption': caption,
    'timestamp': timestamp,
    'prev': prev,
    'sig': sig,
  };

  factory Post.fromJson(Map<String, dynamic> j) => Post(
    profileCid: j['profile_cid'] as String,
    videoCid: j['video_cid'] as String,
    thumbnailCid: j['thumbnail_cid'] as String? ?? '',
    caption: j['caption'] as String? ?? '',
    timestamp: j['timestamp'] as int,
    prev: j['prev'] as String?,
    sig: j['sig'] as String,
  );
}

class LocalIdentity {
  final String pubkey;
  final String profileCid;
  final String ipnsKey;  // Nostr npub
  String? latestPostCid;
  int donatedBytes;

  LocalIdentity({
    required this.pubkey,
    required this.profileCid,
    required this.ipnsKey,
    this.latestPostCid,
    this.donatedBytes = 0,
  });

  Map<String, dynamic> toJson() => {
    'pubkey': pubkey,
    'profile_cid': profileCid,
    'ipns_key': ipnsKey,
    'latest_post_cid': latestPostCid,
    'donated_bytes': donatedBytes,
  };

  factory LocalIdentity.fromJson(Map<String, dynamic> j) => LocalIdentity(
    pubkey: j['pubkey'] as String,
    profileCid: j['profile_cid'] as String,
    ipnsKey: j['ipns_key'] as String,
    latestPostCid: j['latest_post_cid'] as String?,
    donatedBytes: j['donated_bytes'] as int? ?? 0,
  );
}

class PinnedItem {
  final String cid;
  final int sizeBytes;
  final int pinnedAt;
  final String type;
  final String authorPubkey;

  const PinnedItem({
    required this.cid,
    required this.sizeBytes,
    required this.pinnedAt,
    required this.type,
    required this.authorPubkey,
  });

  Map<String, dynamic> toJson() => {
    'cid': cid,
    'size_bytes': sizeBytes,
    'pinned_at': pinnedAt,
    'type': type,
    'author_pubkey': authorPubkey,
  };

  factory PinnedItem.fromJson(Map<String, dynamic> j) => PinnedItem(
    cid: j['cid'] as String,
    sizeBytes: j['size_bytes'] as int? ?? 0,
    pinnedAt: j['pinned_at'] as int,
    type: j['type'] as String? ?? 'post',
    authorPubkey: j['author_pubkey'] as String? ?? '',
  );
}
