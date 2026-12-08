import { Pressable, Text } from 'react-native';
import { router } from 'expo-router';
import { C } from './ui';

export default function Back() {
  return (
    <Pressable onPress={() => router.back()} accessibilityRole="button" style={{ minHeight: 44, justifyContent: 'center' }}>
      <Text style={{ color: C.brassInk, fontWeight: '600' }}>‹ Back</Text>
    </Pressable>
  );
}
