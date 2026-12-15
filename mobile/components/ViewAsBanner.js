import { useState } from 'react';
import { Pressable, Text, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { router } from 'expo-router';
import { useShop } from '../lib/shop';
import { ROLE_LABEL } from '../lib/format';

// Shown on every screen while an Executive is viewing the app as someone else.
export default function ViewAsBanner() {
  const { viewAs, stopViewAs } = useShop();
  const insets = useSafeAreaInsets();
  const [busy, setBusy] = useState(false);
  if (!viewAs) return null;
  return (
    <View style={{ backgroundColor: '#B3261E', paddingTop: insets.top + 6, paddingBottom: 8, paddingHorizontal: 16,
                   flexDirection: 'row', alignItems: 'center', gap: 10 }}>
      <Text style={{ color: '#fff', flex: 1, fontSize: 13 }} numberOfLines={2}>
        Viewing as <Text style={{ fontWeight: '700' }}>{viewAs.name}</Text> · {ROLE_LABEL[viewAs.role]}
      </Text>
      <Pressable
        accessibilityRole="button"
        disabled={busy}
        onPress={async () => { setBusy(true); await stopViewAs(); setBusy(false); router.replace('/'); }}
        style={{ backgroundColor: '#fff', borderRadius: 8, paddingHorizontal: 12, minHeight: 36, justifyContent: 'center' }}
      >
        <Text style={{ color: '#B3261E', fontWeight: '700' }}>{busy ? '…' : 'Exit'}</Text>
      </Pressable>
    </View>
  );
}
